#pragma once
#include "fel_packet.h"
#include "../mvhevc_views.h"
#include <android/api-level.h>
#include <android/log.h>
#include <media/NdkImageReader.h>
#include <media/NdkMediaCodec.h>
#include <sys/system_properties.h>
#include <atomic>
#include <chrono>
#include <deque>
#include <map>
#include <mutex>
#include <thread>

namespace quest {
// Must match AVQuestFel in the FFmpeg overlay. The registration checks the size.
struct FelMetadata {
    MvhevcDovi view;
    float offset[3], slope[3], threshold[3], limit[3];
    int32_t width, height, el_depth, resample, bl_depth, output_depth;
    bool residual() const {
        for (int i=0; i<3; ++i)
            if (limit[i] > 0 && (slope[i] > 0 || threshold[i] > 0)) return true;
        return false;
    }
};

inline bool fel_supported() {
    char model[PROP_VALUE_MAX]{}, device[PROP_VALUE_MAX]{}, brand[PROP_VALUE_MAX]{};
    __system_property_get("ro.product.model", model);
    __system_property_get("ro.product.device", device);
    __system_property_get("ro.product.brand", brand);
    char manufacturer[PROP_VALUE_MAX]{}, board[PROP_VALUE_MAX]{};
    __system_property_get("ro.product.manufacturer", manufacturer);
    __system_property_get("ro.board.platform", board);
#ifndef NDEBUG
    char value[PROP_VALUE_MAX]{};
    if (__system_property_get("debug.vrpp.fel", value) && value[0]=='0') return false;
#endif
    return fel_device(model,device,brand,android_get_device_api_level(),manufacturer,board);
}

// Packet producer runs on the FFmpeg decoder thread. Only the texture producer
// touches the EL MediaCodec, ImageReader and GL. The registry never holds a
// Java object or an address supplied by the media file.
class FelStream {
    using Listener = void (*)(int,int,int64_t,const uint8_t*,int,const void*,int);
    using Install = int (*)(Listener,int);
    inline static std::mutex registry;
    inline static std::map<int,FelStream*> sources;
    inline static unsigned next = 0;
    int id = 0;
    struct Unit : FelPacket { FelMetadata meta{}; };
    std::mutex mutex;
    std::deque<Unit> incoming, feed;
    size_t bytes = 0;
    unsigned serial = 0, applied = 0;
    bool ended = false, eos = false;
    std::map<int64_t,FelMetadata> sent;
    int64_t previous = INT64_MIN;
    bool reordered = false;
    AMediaCodec* decoder = nullptr;
    AImageReader* reader = nullptr;
    AImage* held = nullptr;
    int64_t heldPts = INT64_MIN;
    FelMetadata heldMeta{};
    bool started = false;
    std::atomic<bool> failed{false};
    std::atomic<bool> saw_mel{false};
    static void receive(int cookie, int event, int64_t pts, const uint8_t* data, int len,
                        const void* meta, int size) {
        std::lock_guard<std::mutex> guard(registry);
        auto it = sources.find(cookie);
        if (it == sources.end()) return;
        auto& s = *it->second;
        if (s.failed) return;
        std::lock_guard<std::mutex> lock(s.mutex);
        if (!event) {
            s.incoming.clear(); s.bytes = 0; s.ended = false; ++s.serial;
            return;
        }
        if (event == 2) { s.ended = true; return; }
        if (event != 1 || size != sizeof(FelMetadata)) return;
        Unit packet;
        packet.pts = pts;
        if (!packet.extract(data,len)) return;
        if (meta) memcpy(&packet.meta,meta,sizeof(packet.meta));
        if (!s.active && !packet.meta.residual()) {
            if (meta && mel_mapping(packet.meta)) s.saw_mel = true;
            return;
        }
        if (s.incoming.size() >= 192 || s.bytes + packet.bytes.size() > 48*1024*1024) {
            s.incoming.clear(); s.bytes = 0; ++s.serial;
        }
        if (!s.active.exchange(true))
            __android_log_print(ANDROID_LOG_INFO,"QuestMpvSource","P7 FEL stream %d: BL %dx%d EL depth=%d resample=%d",
                cookie,packet.meta.width,packet.meta.height,packet.meta.el_depth,packet.meta.resample);
        s.bytes += packet.bytes.size();
        s.incoming.emplace_back(std::move(packet));
    }
    void clear() {
        if (held) AImage_delete(held);
        held = nullptr;
        if (decoder && started) AMediaCodec_stop(decoder);
        if (decoder) AMediaCodec_delete(decoder);
        if (reader) AImageReader_delete(reader);
        reader = nullptr; decoder = nullptr;
        sent.clear(); feed.clear();
        started = eos = reordered = false;
        previous = heldPts = INT64_MIN;
    }
    bool open(const FelMetadata& m) {
        const int scale = m.resample ? 2 : 1;
        int w = m.width/scale, h = m.height/scale;
        if (w < 64 || h < 64 || w > 4096 || h > 2160) return false;
        ANativeWindow* surface = nullptr;
        if (AImageReader_newWithUsage(w,h,AIMAGE_FORMAT_PRIVATE,AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE,
                                      4,&reader) != AMEDIA_OK ||
            AImageReader_getWindow(reader,&surface) != AMEDIA_OK) return false;
        // PICO 4 on Android 10 exposes only the Qualcomm OMX component.
        // Keep the EL on hardware even when a software HEVC codec is listed.
        const char* codec = "c2.qti.hevc.decoder";
        decoder = AMediaCodec_createCodecByName(codec);
        if (!decoder) {
            codec = "OMX.qcom.video.decoder.hevc";
            decoder = AMediaCodec_createCodecByName(codec);
        }
        if (!decoder) return false;
        AMediaFormat* fmt = AMediaFormat_new();
        if (!fmt) return false;
        AMediaFormat_setString(fmt,AMEDIAFORMAT_KEY_MIME,"video/hevc");
        AMediaFormat_setInt32(fmt,AMEDIAFORMAT_KEY_WIDTH,w);
        AMediaFormat_setInt32(fmt,AMEDIAFORMAT_KEY_HEIGHT,h);
        AMediaFormat_setInt32(fmt,AMEDIAFORMAT_KEY_MAX_INPUT_SIZE,4*1024*1024);
        AMediaFormat_setInt32(fmt,"allow-frame-drop",0);
        AMediaFormat_setInt32(fmt,"priority",0);
        auto status = AMediaCodec_configure(decoder,fmt,surface,nullptr,0);
        AMediaFormat_delete(fmt);
        started = status == AMEDIA_OK && AMediaCodec_start(decoder)==AMEDIA_OK;
        if (started) __android_log_print(ANDROID_LOG_INFO,"QuestMpvSource",
            "P7 FEL EL decoder %s %dx%d",codec,w,h);
        return started;
    }
    bool fail(const char* cause) {
        if (!failed.exchange(true))
            __android_log_print(ANDROID_LOG_WARN,"QuestMpvSource","P7 FEL fallback to base layer: %s",cause);
        clear();
        return false;
    }
public:
    std::atomic<bool> active{false};
    std::atomic<uint64_t> frames{0}, missed{0};
    ~FelStream() {
        { std::lock_guard<std::mutex> lock(registry); sources.erase(id); }
        clear();
    }
    int attach() {
        static const bool installed = []{
            void* lib = dlopen("libavcodec.so", RTLD_NOW);
            auto install = reinterpret_cast<Install>(lib ? dlsym(lib,"av_quest_fel_listener") : nullptr);
            return install && install(receive,sizeof(FelMetadata));
        }();
        if (!installed) return 0;
        std::lock_guard<std::mutex> guard(registry);
        if (!id) {
            do { id = int(++next & 0x7fffffffU); } while (!id || sources.count(id));
            sources[id] = this;
        }
        return id;
    }
    bool available() const { return active && !failed; }
    // Stream identification survives a seek or a failed enhancement decoder.
    // A later non-zero residual takes precedence over a flat first scene.
    const char* layer_type() const { return active ? "FEL" : saw_mel ? "MEL" : ""; }
    // Keep a matching image through GL completion. A later output is retained,
    // never substituted for the requested picture. No wall-clock timestamps.
    bool match(int64_t pts, AHardwareBuffer** out, FelMetadata* metadata) {
        bool end;
        {
            std::unique_lock<std::mutex> lock(mutex);
            if (serial != applied) {
                applied = serial;
                lock.unlock();
                clear();
                lock.lock();
                if (serial != applied) return false;
            }
            if (feed.size() + incoming.size() > 240) {
                lock.unlock();
                return fail("EL backlog");
            }
            while (!incoming.empty()) {
                feed.emplace_back(std::move(incoming.front()));
                incoming.pop_front();
            }
            bytes = 0;
            end = ended;
        }
        if (!decoder) {
            for (;;) {
                if (!fel_random_access(feed,end) || feed.front().pts > pts + 1000) return false;
                if (feed.front().meta.residual()) break;
                feed.pop_front();
            }
            if (!open(feed.front().meta)) return fail("EL MediaCodec unavailable");
        }
        // Exact seeks may ask for the first *visible* image after a whole
        // GOP of preroll. Consume discarded EL output before publishing it.
        const bool preroll = sent.empty() && !feed.empty() && feed.front().pts < pts - 1000;
        auto deadline = std::chrono::steady_clock::now() +
            std::chrono::milliseconds(preroll ? 250 : sent.empty() ? 80 : 15);
        for (;;) {
            if (held) {
                if (heldPts > pts+1000) return false;
                if (heldPts >= pts-1000) {
                    if (!heldMeta.residual()) return false;
                    *metadata = heldMeta;
                    return AImage_getHardwareBuffer(held,out) == AMEDIA_OK && *out;
                }
                AImage_delete(held); held = nullptr;
            }
            if (std::chrono::steady_clock::now() > deadline) {
                if (missed.load() % 120 == 0)
                    __android_log_print(ANDROID_LOG_WARN,"QuestMpvSource",
                        "P7 FEL timeout pts=%lld queued=%zu pending=%zu preroll=%d",
                        (long long)pts,feed.size(),sent.size(),preroll);
                return false;
            }
            bool progress = false;
            if (!eos && (!feed.empty() || end)) {
                ssize_t i = AMediaCodec_dequeueInputBuffer(decoder,0);
                if (i >= 0) {
                    if (feed.empty()) {
                        if (AMediaCodec_queueInputBuffer(decoder,i,0,0,0,AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM)!=AMEDIA_OK)
                            return fail("EL drain");
                        eos = true;
                    } else {
                        auto& u = feed.front();
                        size_t capacity = 0;
                        uint8_t* buffer = AMediaCodec_getInputBuffer(decoder,i,&capacity);
                        if (!buffer || u.bytes.size()>capacity || sent.size()>=96) return fail("EL input capacity");
                        memcpy(buffer,u.bytes.data(),u.bytes.size());
                        if (AMediaCodec_queueInputBuffer(decoder,i,0,u.bytes.size(),u.pts,0)!=AMEDIA_OK)
                            return fail("EL input");
                        if (previous != INT64_MIN && u.pts < previous) reordered = true;
                        previous = u.pts;
                        sent[u.pts] = u.meta;
                        feed.pop_front();
                    }
                    progress = true;
                } else if (i != AMEDIACODEC_INFO_TRY_AGAIN_LATER) return fail("EL input slot");
            }
            AMediaCodecBufferInfo info{};
            ssize_t slot = AMediaCodec_dequeueOutputBuffer(decoder,&info,progress?0:400);
            if (slot >= 0) {
                if (info.size == 0 && (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM)) {
                    AMediaCodec_releaseOutputBuffer(decoder,slot,false);
                    return false;
                }
                // Normal P7 uses matching BL/EL decode order. Some remuxes use
                // a low-delay BL over a reordered EL. In that case the packet
                // timestamps are already in display order, unlike the EL slices.
                auto it = reordered ? sent.find(info.presentationTimeUs) : sent.begin();
                if (it == sent.end()) return fail("unknown EL timestamp");
                heldPts = it->first; heldMeta = it->second;
                sent.erase(it);
                bool take = heldPts >= pts-1000;
                if (AMediaCodec_releaseOutputBuffer(decoder,slot,take)!=AMEDIA_OK) return fail("EL output");
                if (!take) continue;
                for (int i=0; i<100; ++i) {
                    auto status = AImageReader_acquireNextImage(reader,&held);
                    if (status==AMEDIA_OK && held) break;
                    if (status!=AMEDIA_IMGREADER_NO_BUFFER_AVAILABLE) return fail("EL reader");
                    std::this_thread::sleep_for(std::chrono::microseconds(100));
                }
                if (!held) return fail("EL image timeout");
                int64_t ns;
                if (AImage_getTimestamp(held,&ns)!=AMEDIA_OK || ns/1000!=info.presentationTimeUs)
                    return fail("EL surface timestamp");
            } else if (slot == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) {
                auto fmt = AMediaCodec_getOutputFormat(decoder);
                if (fmt) AMediaFormat_delete(fmt);
            } else if (slot != AMEDIACODEC_INFO_TRY_AGAIN_LATER && slot != AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED)
                return fail("EL decoder error");
            else if (!progress && feed.empty() && !end && sent.empty()) return false;
        }
    }
    void abandon() { fail("GPU import or shader"); }
};
} // namespace quest
