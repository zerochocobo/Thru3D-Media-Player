#include <jni.h>
#include <android/native_window_jni.h>
#include <media/NdkMediaCodec.h>
#include <aaudio/AAudio.h>
#include <android/log.h>
#include <opus_multistream.h>
#include <atomic>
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
    std::atomic<int> received{0}, displayed{0}, audioFrames{0}, failed{0}, stage{0};
    std::atomic<int> width{0}, height{0}, fps{0}, codecId{0}, targetKbps{0};
} video;
struct Audio {
    OpusMSDecoder* decoder = nullptr;
    AAudioStream* output = nullptr;
    int samples = 0;
    std::vector<int16_t> pcm;
} audio;
bool active = false;

void closeCodec() {
    video.running = false;
    if (video.drain.joinable()) video.drain.join();
    if (video.codec) {
        AMediaCodec_stop(video.codec);
        AMediaCodec_delete(video.codec);
        video.codec = nullptr;
    }
}

int configure(int format, int width, int height, int fps, void*, int) {
    std::lock_guard<std::mutex> guard(video.lock);
    if (!video.target || width <= 0 || height <= 0 || width > 4096 || height > 2160) return -1;
    const char* mime = (format & VIDEO_FORMAT_MASK_H265) ? "video/hevc" : "video/avc";
    video.width = width;
    video.height = height;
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
    video.drain = std::thread([] {
        while (video.running) {
            AMediaCodecBufferInfo frame{};
            ssize_t slot = AMediaCodec_dequeueOutputBuffer(video.codec, &frame, 8000);
            if (slot >= 0) {
                bool show = video.running && (frame.flags & AMEDIACODEC_BUFFER_FLAG_CODEC_CONFIG) == 0;
                if (AMediaCodec_releaseOutputBuffer(video.codec, slot, show) == AMEDIA_OK && show)
                    ++video.displayed;
            } else if (slot < AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED) {
                video.failed = -101;
                return;
            }
        }
    });
    return 0;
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
    AAudioStreamBuilder* b = nullptr;
    if (AAudio_createStreamBuilder(&b) != AAUDIO_OK) return 0;
    AAudioStreamBuilder_setDirection(b, AAUDIO_DIRECTION_OUTPUT);
    AAudioStreamBuilder_setFormat(b, AAUDIO_FORMAT_PCM_I16);
    AAudioStreamBuilder_setSampleRate(b, cfg->sampleRate);
    AAudioStreamBuilder_setChannelCount(b, 2);
    AAudioStreamBuilder_setPerformanceMode(b, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
    if (AAudioStreamBuilder_openStream(b, &audio.output) == AAUDIO_OK) {
        AAudioStream_setBufferSizeInFrames(audio.output, 3 * AAudioStream_getFramesPerBurst(audio.output));
        AAudioStream_requestStart(audio.output);
    }
    AAudioStreamBuilder_delete(b);
    return 0;
}

void playAudio(char* data, int length) {
    if (!audio.output || !audio.decoder) return;
    int frames = opus_multistream_decode(audio.decoder, (const unsigned char*)data, length,
                                         audio.pcm.data(), audio.samples, 0);
    if (frames > 0 && AAudioStream_write(audio.output, audio.pcm.data(), frames, 8000000) > 0)
        ++video.audioFrames;
}
void cleanupAudio() {
    if (audio.output) {
        AAudioStream_requestStop(audio.output);
        AAudioStream_close(audio.output);
        audio.output = nullptr;
    }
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

API jintArray JNICALL PC(stats)(JNIEnv* env, jobject) {
    // PcConnection serializes playing polls with stop. The control mutex is only
    // valid during a session. Keep the first five counters stable for the watchdog.
    RTP_VIDEO_STATS v{};
    RTP_AUDIO_STATS a{};
    uint32_t rtt = 0;
    LiGetRTPVideoStats(&v);
    LiGetRTPAudioStats(&a);
    bool timed = LiGetEstimatedRttInfo(&rtt, nullptr);
    jint values[] = {video.received, video.displayed, video.audioFrames, video.failed, video.stage,
                     video.width, video.height, video.fps, video.codecId, video.targetKbps,
                     static_cast<jint>(v.byteCountReceived), static_cast<jint>(a.byteCountReceived),
                     timed ? static_cast<jint>(rtt) : -1};
    constexpr jsize count = sizeof(values) / sizeof(values[0]);
    auto result = env->NewIntArray(count);
    if (result) env->SetIntArrayRegion(result,0,count,values);
    return result;
}

// The local gamepad is opt-in per connection. A zero mask releases every button and removes slot 0.
API jint JNICALL PC(gamepad)(JNIEnv*, jobject, jint op, jint flags, jint lt, jint rt,
                             jint x, jint y, jint rx, jint ry) {
    if (!active) return -1;
    switch (op) {
        case 0: return LiSendMultiControllerEvent(0,0,0,0,0,0,0,0,0);
        case 1: return LiSendControllerArrivalEvent(0,1,LI_CTYPE_XBOX,
            A_FLAG | B_FLAG | X_FLAG | Y_FLAG | UP_FLAG | DOWN_FLAG | LEFT_FLAG | RIGHT_FLAG |
            LB_FLAG | RB_FLAG | PLAY_FLAG | BACK_FLAG | LS_CLK_FLAG | RS_CLK_FLAG | SPECIAL_FLAG,
            LI_CCAP_ANALOG_TRIGGERS);
        case 2: return LiSendMultiControllerEvent(0,1,flags,lt,rt,x,y,rx,ry);
        default: return -1;
    }
}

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
