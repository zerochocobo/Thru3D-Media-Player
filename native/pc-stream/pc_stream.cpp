#include <jni.h>
#include <android/native_window_jni.h>
#include <media/NdkMediaCodec.h>
#include "audio_output.h"
#include "pad_shake.h"
#include <algorithm>
#include <android/log.h>
#include <opus_multistream.h>
#include <atomic>
#include <chrono>
#include <thread>
#include <string>
#include <vector>
#include <mutex>
#include <cstring>
extern "C" {
#include "Limelight.h"
}

// Exactly one active GameStream session. The Kotlin connection executor owns start/stop.
// Core callbacks never call Java on a media thread.
#define PC(name) Java_org_vrpassthroughplayer_plugin_PcNative_##name
#define API extern "C" JNIEXPORT
namespace {
struct Utf {
    JNIEnv* e;
    jstring s;
    const char* p;
    Utf(JNIEnv* env, jstring str) : e(env), s(str), p(env->GetStringUTFChars(str, nullptr)) {}
    ~Utf() { if (p) e->ReleaseStringUTFChars(s, p); }
};
struct Video {
    std::mutex lock;
    ANativeWindow* target = nullptr;
    AMediaCodec* codec = nullptr;
    std::thread drain;
    std::atomic<bool> running{false};
    std::atomic<uint32_t> psVideoBytes{0};
    std::atomic<int> received{0}, displayed{0}, audioFrames{0}, failed{0}, stage{0};
    std::atomic<int> width{0}, height{0}, fps{0}, codecId{0}, targetKbps{0};
} video;

// A console may switch video profiles without reconnecting. MediaCodec reports
// the decoded image, including any crop used for aligned codec buffers.
void recordDecodedSize(AMediaFormat* format) {
    if (!format) return;
    int32_t w = 0, h = 0, left = 0, right = 0, top = 0, bottom = 0;
    AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_WIDTH, &w);
    AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_HEIGHT, &h);
    // The NDK keeps the crop as one inclusive rectangle. crop-left and its siblings
    // exist only in the Java MediaFormat, and 1080p came out as 1088 without this.
    if (AMediaFormat_getRect(format,AMEDIAFORMAT_KEY_DISPLAY_CROP,&left,&top,&right,&bottom) &&
        left >= 0 && top >= 0 && left <= right && top <= bottom && right < w && bottom < h) {
        w = right - left + 1;
        h = bottom - top + 1;
    }
    if (w > 0 && h > 0) {
        video.width = w;
        video.height = h;
    }
    AMediaFormat_delete(format);
}

struct Audio {
    OpusMSDecoder* decoder = nullptr;
    pc_stream::AudioOutput output;
    std::atomic<int> decoded{0}, nonzero{0};
    int samples = 0;
    std::vector<int16_t> pcm;
} audio;
bool active = false;
int64_t nowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}
PadShake padShake;
std::atomic<int> padShakes{0};       // vibration messages

void closeCodec() {
    video.running = false;
    if (video.drain.joinable()) video.drain.join();
    if (video.codec) {
        AMediaCodec_stop(video.codec);
        AMediaCodec_delete(video.codec);
        video.codec = nullptr;
    }
}

int configureDecoder(int format, int width, int height, int fps, bool console) {
    std::lock_guard<std::mutex> guard(video.lock);
    if (!video.target || width <= 0 || height <= 0 || width > 4096 || height > 2160) return -1;
    const char* mime = (format & VIDEO_FORMAT_MASK_H265) ? "video/hevc" : "video/avc";
    video.width = console ? 0 : width;
    video.height = console ? 0 : height;
    video.fps = fps;
    video.codecId = (format & VIDEO_FORMAT_MASK_H265) ? 265 : 264;
    video.codec = AMediaCodec_createDecoderByType(mime);
    if (!video.codec) return -1;
    AMediaFormat* f = AMediaFormat_new();
    AMediaFormat_setString(f, AMEDIAFORMAT_KEY_MIME, mime);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_WIDTH, width);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_HEIGHT, height);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_FRAME_RATE, fps);
    AMediaFormat_setInt32(f, "low-latency", 1);
    AMediaFormat_setInt32(f, AMEDIAFORMAT_KEY_MAX_INPUT_SIZE, width * height);
    media_status_t ret = AMediaCodec_configure(video.codec, f, video.target, nullptr, 0);
    AMediaFormat_delete(f);
    if (ret != AMEDIA_OK || AMediaCodec_start(video.codec) != AMEDIA_OK) {
        closeCodec();
        return -1;
    }
    video.running = true;
    video.drain = std::thread([console] {
        while (video.running) {
            AMediaCodecBufferInfo frame{};
            ssize_t slot = AMediaCodec_dequeueOutputBuffer(video.codec, &frame, 8000);
            if (slot >= 0) {
                bool show = video.running && (frame.flags & AMEDIACODEC_BUFFER_FLAG_CODEC_CONFIG) == 0;
                if (AMediaCodec_releaseOutputBuffer(video.codec, slot, show) == AMEDIA_OK && show)
                    ++video.displayed;
            } else if (console && slot == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) {
                recordDecodedSize(AMediaCodec_getOutputFormat(video.codec));
            } else if (slot < AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED) {
                video.failed = -101;
                return;
            }
        }
    });
    return 0;
}

int configure(int format, int width, int height, int fps, void*, int) {
    return configureDecoder(format, width, height, fps, false);
}

int submit(PDECODE_UNIT unit) {
    ++video.received;
    if (!video.running || unit->fullLength <= 0) return DR_NEED_IDR;
    ssize_t index = AMediaCodec_dequeueInputBuffer(video.codec, 10000);
    if (index < 0) return DR_NEED_IDR;
    size_t size = 0, used = 0;
    uint8_t* data = AMediaCodec_getInputBuffer(video.codec, index, &size);
    // An IDR unit includes the in-band SPS/PPS (and VPS on HEVC).
    for (auto p = unit->bufferList; p; p = p->next) {
        if (!data || p->length < 0 || size_t(p->length) > size - used) {
            AMediaCodec_queueInputBuffer(video.codec, index, 0, 0, 0, 0);
            return DR_NEED_IDR;
        }
        memcpy(data + used, p->data, p->length);
        used += p->length;
    }
    return AMediaCodec_queueInputBuffer(video.codec, index, 0, used, unit->presentationTimeUs, 0)
           == AMEDIA_OK ? DR_OK : DR_NEED_IDR;
}

void cleanupVideo() {
    std::lock_guard<std::mutex> guard(video.lock);
    closeCodec();
}

int setupAudio(int, const POPUS_MULTISTREAM_CONFIGURATION cfg, void*, int) {
    if (cfg->channelCount != 2 || cfg->samplesPerFrame <= 0 || cfg->samplesPerFrame > 5760) return -1;
    int err = 0;
    audio.decoder = opus_multistream_decoder_create(cfg->sampleRate, 2, cfg->streams, cfg->coupledStreams, cfg->mapping, &err);
    if (!audio.decoder) return -1;
    audio.samples = cfg->samplesPerFrame;
    audio.pcm.resize(audio.samples * 2);
    audio.decoded = audio.nonzero = 0;
    audio.output.start(cfg->sampleRate);
    return 0;
}

void playAudio(char* data, int length) {
    if (!audio.decoder) return;
    int frames = opus_multistream_decode(audio.decoder, (const unsigned char*)data, length,
                                         audio.pcm.data(), audio.samples, 0);
    if (frames <= 0) return;
    ++audio.decoded;
    if (std::any_of(audio.pcm.begin(), audio.pcm.begin() + frames * 2, [](int16_t s) { return s != 0; }))
        ++audio.nonzero;
    if (audio.output.write(audio.pcm.data(), frames)) ++video.audioFrames;
}
void cleanupAudio() {
    audio.output.close();
    if (audio.decoder) opus_multistream_decoder_destroy(audio.decoder);
    audio.decoder = nullptr;
}
}

API jobjectArray JNICALL PC(identity)(JNIEnv* env, jobject) {
    CLIENT_KEYPAIR_CONFIG cfg{};
    cfg.commonName = "Thru3D";
    cfg.algorithm = "RSA";
    cfg.parameter = "2048";
    auto keys = LiGenerateClientKeyPair(&cfg);
    if (!keys) {
        __android_log_print(ANDROID_LOG_WARN, "Thru3D-PC", "Could not generate streaming client identity");
        return nullptr;
    }
    auto result = env->NewObjectArray(2, env->FindClass("java/lang/String"), nullptr);
    env->SetObjectArrayElement(result, 0, env->NewStringUTF(keys->clientCertPem));
    env->SetObjectArrayElement(result, 1, env->NewStringUTF(keys->clientKeyPem));
    LiFreeClientKeyPair(keys);
    return result;
}

API jstring JNICALL PC(pin)(JNIEnv* env, jobject) {
    auto str = LiGeneratePairingPin();
    if (!str) return nullptr;
    auto result = env->NewStringUTF(str);
    LiFreePairingPin(str);
    return result;
}

// Let the upstream state machine select each handshake request. The transport
// remembers the temporary certificate only for the duration of this attempt.
API jint JNICALL PC(pair)(JNIEnv* env, jobject, jobject host, jstring pin, jstring cert, jstring key, jstring id) {
    Utf p(env,pin), c(env,cert), k(env,key), token(env,id);
    PAIRING_CONFIG cfg{};
    cfg.pin = p.p; cfg.clientCertPem = c.p; cfg.clientKeyPem = k.p;
    cfg.uniqueId = token.p; cfg.clientDeviceName = "Thru3D";
    auto ctx = LiAllocatePairingContext(&cfg);
    if (!ctx) {
        __android_log_print(ANDROID_LOG_WARN, "Thru3D-PC", "Could not initialize pairing");
        return LI_PS_CRYPTO_ERROR;
    }
    auto method = env->GetMethodID(env->GetObjectClass(host), "exchange",
        "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ILjava/lang/String;[B)[B");
    std::vector<uint8_t> body;
    PHTTP_REQUEST_DATA req = nullptr;
    int status = LI_PS_FAILED;
    while (method && (status = LiNextPairingStep(ctx, &req, body.empty() ? nullptr : body.data(),
                                                body.size())) == LI_PS_SEND_REQ) {
        env->PushLocalFrame(12);
        auto text = [env](const char* s) { return env->NewStringUTF(s ? s : ""); };
        jbyteArray post = nullptr;
        if (req->postBody) {
            post = env->NewByteArray(req->postBodyLength);
            env->SetByteArrayRegion(post, 0, req->postBodyLength, (const jbyte*)req->postBody);
        }
        auto reply = (jbyteArray)env->CallObjectMethod(host, method, text(req->path), text(req->query),
                text(req->useHttps ? req->unverifiedCertPem : nullptr), (jint)req->timeoutMs, text(req->contentType), post);
        LiFreeHttpRequestData(req);
        req = nullptr;
        if (env->ExceptionCheck()) { env->PopLocalFrame(nullptr); status = LI_PS_FAILED; break; }
        body.resize(reply ? env->GetArrayLength(reply) : 0);
        if (!body.empty()) env->GetByteArrayRegion(reply, 0, body.size(), (jbyte*)body.data());
        env->PopLocalFrame(nullptr);
    }
    LiFreePairingContext(ctx);
    // Kotlin records the failure stage and cancellation. The final body here
    // may belong to /unpair cleanup, not to the request that actually failed.
    return status;
}

API jstring JNICALL PC(launchFlags)(JNIEnv* env, jobject) {
    return env->NewStringUTF(LiGetLaunchUrlQueryParameters());
}

API jboolean JNICALL PC(attach)(JNIEnv* env, jobject, jobject surface) {
    auto next = surface ? ANativeWindow_fromSurface(env, surface) : nullptr;
    std::lock_guard<std::mutex> guard(video.lock);
    if (surface && !next) return false;
    if (video.codec && (!next || AMediaCodec_setOutputSurface(video.codec, next) != AMEDIA_OK)) {
        if (next) ANativeWindow_release(next);
        return false;
    }
    if (video.target) ANativeWindow_release(video.target);
    video.target = next;
    return true;
}

API jint JNICALL PC(start)(JNIEnv* env, jobject, jstring host, jstring version, jstring gfe,
        jstring session, jint formats, jbyteArray key, jint kid, jint width, jint height, jint bitrate, jboolean hevc) {
    if (active || env->GetArrayLength(key) != 16) return -1;
    Utf h(env,host), v(env,version), g(env,gfe), s(env,session);
    SERVER_INFORMATION info{};
    LiInitializeServerInformation(&info);
    info.address = h.p; info.serverInfoAppVersion = v.p; info.serverInfoGfeVersion = g.p;
    info.rtspSessionUrl = s.p; info.serverCodecModeSupport = formats;
    STREAM_CONFIGURATION cfg{};
    LiInitializeStreamConfiguration(&cfg);
    cfg.width = width; cfg.height = height; cfg.fps = 60; cfg.bitrate = bitrate;
    cfg.packetSize = 1024; cfg.streamingRemotely = STREAM_CFG_LOCAL;
    cfg.audioConfiguration = AUDIO_CONFIGURATION_STEREO;
    cfg.supportedVideoFormats = VIDEO_FORMAT_H264 | (hevc ? VIDEO_FORMAT_H265 : 0);
    cfg.clientRefreshRateX100 = 6000;
    cfg.encryptionFlags = ENCFLG_ALL;
    cfg.colorSpace = COLORSPACE_REC_709;
    env->GetByteArrayRegion(key, 0, 16, (jbyte*)cfg.remoteInputAesKey);
    for (int i=0; i<4; ++i) cfg.remoteInputAesIv[i] = (uint32_t(kid) >> (24-8*i)) & 255;
    CONNECTION_LISTENER_CALLBACKS events{};
    LiInitializeConnectionCallbacks(&events);
    events.connectionTerminated = [](int reason){ video.failed = reason ? reason : -1; };
    events.stageStarting = [](int stage) { video.stage = stage; };
    padShake.reset();
    padShakes = 0;
    events.rumble = [](unsigned short pad, unsigned short heavy, unsigned short light) {
        if (pad) return;
        padShake.set(heavy, light, nowMs());
        ++padShakes;
    };
    DECODER_RENDERER_CALLBACKS images{};
    LiInitializeVideoCallbacks(&images);
    images.setup = configure; images.submitDecodeUnit = submit; images.cleanup = cleanupVideo;
    AUDIO_RENDERER_CALLBACKS sound{};
    LiInitializeAudioCallbacks(&sound);
    sound.init = setupAudio; sound.decodeAndPlaySample = playAudio; sound.cleanup = cleanupAudio;
    video.failed = 0; video.stage = 0; video.received = 0; video.displayed = 0; video.audioFrames = 0;
    video.targetKbps = bitrate;
    int rc = LiStartConnection(&info, &cfg, &events, &images, &sound, nullptr, 0, nullptr, 0);
    active = rc == 0;
    if (rc) __android_log_print(ANDROID_LOG_WARN, "Thru3D-PC", "Stream stage %d failed (%d)", video.stage.load(), rc);
    return rc;
}

API void JNICALL PC(stop)(JNIEnv*, jobject) {
    if (active) LiStopConnection();
    active = false;
}

API void JNICALL PC(interrupt)(JNIEnv*, jobject) { LiInterruptConnection(); }

#include "../ps5-stream/remote_play.inc"

API jintArray JNICALL PC(stats)(JNIEnv* env, jobject) {
    // PcConnection serializes playing polls with stop. The control mutex is only
    // valid during a session. Keep the first five counters stable for the watchdog.
    RTP_VIDEO_STATS v{};
    RTP_AUDIO_STATS a{};
    uint32_t rtt = 0;
    if (active) {
        LiGetRTPVideoStats(&v);
        LiGetRTPAudioStats(&a);
    }
    else if (psActive) v.byteCountReceived = video.psVideoBytes.load();
    bool timed = active && LiGetEstimatedRttInfo(&rtt, nullptr);
    jint values[] = {video.received, video.displayed, video.audioFrames, video.failed, video.stage,
                     video.width, video.height, video.fps, video.codecId, video.targetKbps,
                     static_cast<jint>(v.byteCountReceived), static_cast<jint>(a.byteCountReceived),
                     timed ? static_cast<jint>(rtt) : psActive ? psEcho.milliseconds() : -1,
#ifdef __ANDROID__
                     audio.decoded, audio.nonzero, audio.output.failures, audio.output.lastError,
                     // A PS5 only: sound frames restored from copies, lost, times the queue ran dry,
                     // frames dropped to catch up, vibration messages and packets.
                     psTrail.order.repaired, psTrail.order.missing, psTrail.queue.dry, psTrail.queue.trimmed,
                     // The vibration messages of a computer are counted in the same place.
                     active ? padShakes.load() : psTrail.rumbles.load(), psTrail.waves,
                     // A PS5 only: packets of the picture, and how many of them were lost.
                     psActive ? static_cast<jint>(psPackets.sent) : 0, psActive ? static_cast<jint>(psPackets.lost) : 0,
#endif
    };
    constexpr jsize count = sizeof(values) / sizeof(values[0]);
    auto result = env->NewIntArray(count);
    if (result) env->SetIntArrayRegion(result,0,count,values);
    return result;
}

// Slot 0 is opt-in per connection: a gamepad connected to the headset, or both VR controllers as one
// (flags of the arrival set), which can vibrate. A zero mask releases every button and removes it.
API jint JNICALL PC(gamepad)(JNIEnv*, jobject, jint op, jint flags, jint lt, jint rt,
                             jint x, jint y, jint rx, jint ry) {
    if (!active) return psPad(op, flags, lt, rt, x, y, rx, ry); // -1 without a console either
    switch (op) {
        case 0:
            padShake.reset();
            return LiSendMultiControllerEvent(0,0,0,0,0,0,0,0,0);
        case 1: {
            const int plugged = LiSendControllerArrivalEvent(0,1,LI_CTYPE_XBOX,
                A_FLAG | B_FLAG | X_FLAG | Y_FLAG | UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG |
                LB_FLAG | RB_FLAG | PLAY_FLAG | BACK_FLAG | LS_CLK_FLAG | RS_CLK_FLAG | SPECIAL_FLAG,
                LI_CCAP_ANALOG_TRIGGERS | (flags ? LI_CCAP_RUMBLE : 0));
            // Windows' virtual gamepad starts with its sticks a tenth off centre, and the host drops a
            // first report that is all zero as no change. One step off centre replaces both.
            if (plugged == 0) LiSendMultiControllerEvent(0,1,0,0,0,1,0,0,0);
            return plugged;
        }
        case 2: return LiSendMultiControllerEvent(0,1,flags,lt,rt,x,y,rx,ry);
        default: return -1;
    }
}

// heavy motor << 8 | light motor, 0..255 each.
API jint JNICALL PC(rumble)(JNIEnv*, jobject) { return active ? padShake.look(nowMs()) : 0; }

API void JNICALL PC(input)(JNIEnv* env, jobject, jint type, jint x, jint y, jbyteArray text) {
    switch (type) {
        case 0: LiSendMousePositionEvent(x,y,30000,30000); break;
        case 1: LiSendMouseButtonEvent(y ? BUTTON_ACTION_PRESS : BUTTON_ACTION_RELEASE, x); break;
        case 2: LiSendScrollEvent(x); break;
        case 3: LiSendKeyboardEvent(0x8000 | (x & 0xff), y ? KEY_ACTION_DOWN : KEY_ACTION_UP, (x >> 8) & 0x1f); break;
        case 4: if (text) {
            auto bytes = env->GetByteArrayElements(text,nullptr);
            LiSendUtf8TextEvent((const char*)bytes,env->GetArrayLength(text));
            env->ReleaseByteArrayElements(text,bytes,JNI_ABORT);
        } break;
        case 5: LiRequestIdrFrame(); break;
        case 6: LiSendMouseMoveEvent(x,y); break;
        case 12:
            if (x) LiSendHighResScrollEvent(x);
            if (y) LiSendHighResHScrollEvent(y);
            break;
    }
}
