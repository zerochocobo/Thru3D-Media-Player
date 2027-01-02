// LAN sessions share the PC decoder surface. PcConnection serializes ownership.
#include <chiaki/regist.h>
#include <chiaki/session.h>
#include <chiaki/videoreceiver.h>
#include <chiaki/opusdecoder.h>
#include <array>
#include <condition_variable>
#include <cstdio>
#include <sys/system_properties.h>
#include "ps5_audio.h"
#include "ps5_echo.h"
#include "ps5_loss.h"
#include "ps5_sensors.h"
#include "ps5_shake.h"
#define PS(name) Java_org_vrpassthroughplayer_plugin_Ps5Native_##name

namespace {
ChiakiLog psLog{};
bool psReady() {
    static const bool ready = [] {
        chiaki_log_init(&psLog, 0, nullptr, nullptr);
        return chiaki_lib_init() == CHIAKI_ERR_SUCCESS;
    }();
    return ready;
}

struct Registration {
    std::mutex mutex;
    std::condition_variable finished;
    bool done = false, success = false;
    uint8_t keys[32]{}, id[6]{};
    std::string name;
};

void registered(ChiakiRegistEvent* event, void* user) {
    auto& result = *static_cast<Registration*>(user);
    std::lock_guard<std::mutex> guard(result.mutex);
    if (event->type == CHIAKI_REGIST_EVENT_TYPE_FINISHED_SUCCESS && event->registered_host) {
        memcpy(result.keys, event->registered_host->rp_regist_key, 16);
        memcpy(result.keys + 16, event->registered_host->rp_key, 16);
        memcpy(result.id, event->registered_host->server_mac, 6);
        const auto& name = event->registered_host->server_nickname;
        result.name.assign(name, strnlen(name, sizeof(name)));
        result.success = true;
    }
    result.done = true;
    result.finished.notify_one();
}

std::mutex psMutex;
ChiakiSession psSession{};
ChiakiOpusDecoder psAudio{};
ChiakiAudioSink psSink{};            // the decoder's entry points, called on the network thread
bool psOpen = false;
std::atomic<bool> psActive{false};

// Sign on as a DualSense: a game made for the PS5 sends no vibration to a DualShock 4.
// debug.vrpp.ps5.dualsense 0 goes back to the DualShock 4 for a comparison.
bool psDualSense() {
    char value[PROP_VALUE_MAX]{};
    __system_property_get("debug.vrpp.ps5.dualsense", value);
    return value[0] != '0';
}
struct {
    ps5::SoundOrder order;           // network thread
    ps5::SoundQueue queue;
    std::atomic<int> rumbles{0};      // vibration messages
    std::atomic<int> waves{0};        // vibration packets
} psTrail;
ps5::Echo psEcho;                    // in turn, like the session itself
ps5::PacketCount psPackets;          // counted on the network thread
std::atomic<int> psShake{0};         // strongest since the last look, left << 8 | right
std::atomic<int> psShakeNow{0};
std::atomic<int64_t> psShakeAt{0};
std::atomic<int> psRumble{0};        // heavy motor << 8 | light motor, held until the console changes it
std::atomic<int64_t> psRumbleAt{0};
PadWave psPadWave;                   // the same wave for a gamepad connected to the headset
std::atomic<int> psIntensity{1};     // vibration strength set on the console, see PadWave::scaled
std::atomic<int> psLight{-1};        // colour of the light bar, -1 until the console names one

// Consume the refresh request on the video thread: the receiver and its
// current sequence number are only valid here, never on the JNI/UI thread.
std::atomic<bool> psRefresh{false};


bool psVideo(uint8_t* buf, size_t size, int32_t, bool, void*) {
    video.psVideoBytes += static_cast<uint32_t>(size);
    ++video.received;
    if (!video.running || !size) return false;
    if (psRefresh.exchange(false)) {
        auto& connection = psSession.stream_connection;
        auto receiver = connection.video_receiver;
        if (receiver && receiver->frame_index_cur >= 0) {
            const auto frame = static_cast<ChiakiSeqNum16>(receiver->frame_index_cur);
            // Use the same recovery path as Chiaki's video receiver for an undecodable frame.
            stream_connection_send_corrupt_frame(&connection, frame, frame);
        }
    }
    auto index = AMediaCodec_dequeueInputBuffer(video.codec, 10000);
    if (index < 0) { psRefresh = true; return false; }
    size_t capacity = 0;
    auto data = AMediaCodec_getInputBuffer(video.codec, index, &capacity);
    if (!data || size > capacity) {
        AMediaCodec_queueInputBuffer(video.codec, index, 0, 0, 0, 0);
        psRefresh = true;
        return false;
    }
    memcpy(data, buf, size);
    bool queued = AMediaCodec_queueInputBuffer(video.codec, index, 0, size,
        video.received.load() * 1000000LL / std::max(1, video.fps.load()), 0) == AMEDIA_OK;
    if (!queued) psRefresh = true;
    return queued;
}

std::atomic<int> psRecentres{0};      // how often games asked to recentre the motion sensors

// Optional local user passcode. Consume it at most once per connection.
std::string pendingPin;
// Chiaki delivers a complete pair of DualSense effects on its network
// thread. Never take the session lock from a callback: stop joins that thread.
std::mutex effectsLock;
std::array<uint8_t,22> effects{};

void psEvent(ChiakiEvent* event, void*) {
    if (event->type == CHIAKI_EVENT_RUMBLE) {
        psRumbleAt = nowMs();
        psRumble = event->rumble.left << 8 | event->rumble.right;
        ++psTrail.rumbles;
        return;
    }
    if (event->type == CHIAKI_EVENT_TRIGGER_EFFECTS) {
        const auto& fx = event->trigger_effects;
        std::lock_guard<std::mutex> guard(effectsLock);
        effects[0] = fx.type_left;
        memcpy(effects.data() + 1, fx.left, 10);
        effects[11] = fx.type_right;
        memcpy(effects.data() + 12, fx.right, 10);
        return;
    }
    // The game takes the way the pad is held right now as its new middle, as many do on aiming.
    if (event->type == CHIAKI_EVENT_MOTION_RESET) { ++psRecentres; return; }
    if (event->type == CHIAKI_EVENT_HAPTIC_INTENSITY) {
        const int strength = static_cast<int>(event->intensity);
        psIntensity = strength >= 0 && strength <= 3 ? strength : 1;
        return;
    }
    if (event->type == CHIAKI_EVENT_LED_COLOR) {
        psLight = event->led_state[0] << 16 | event->led_state[1] << 8 | event->led_state[2];
        return;
    }
    if (event->type == CHIAKI_EVENT_CONNECTED) psActive = true;
    if (event->type == CHIAKI_EVENT_LOGIN_PIN_REQUEST) {
        if (pendingPin.size() == 4 && !event->login_pin_request.pin_incorrect) {
            chiaki_session_set_login_pin(&psSession,
                reinterpret_cast<const uint8_t*>(pendingPin.data()), pendingPin.size());
            pendingPin.clear();
        } else {
            video.failed = -402;
        }
    }
    if (event->type == CHIAKI_EVENT_QUIT) {
        // Keep why it ended: the console closes the stream when the same player signs in on it.
        char why[49]{};
        if (auto text = event->quit.reason_str)
            for (size_t i = 0; i < sizeof(why) - 1 && text[i]; ++i)
                why[i] = text[i] >= ' ' && text[i] < 127 ? text[i] : '?';
        __android_log_print(ANDROID_LOG_WARN, "Thru3D-PC", "PS5 stream ended: reason %d (%s)",
                            static_cast<int>(event->quit.reason), why);
        video.failed = -420 - static_cast<int>(event->quit.reason);
    }
}

ChiakiControllerState physical{};
ChiakiControllerState touchControllers{};
PadMotion psMotion; // the right VR controller or the gamepad's own sensors, only when the player asked for it
PadSensors psSensors;
ChiakiControllerState rowPad{};  // the row under the picture, and every finger on the touchpad
int rowFinger = -1;              // the one from the row
int padFingers[2] = {-1, -1};    // those on the gamepad's own touchpad
bool padPressed = false;
uint8_t xrLeft = 0, xrRight = 0;

// Preserve the attached gamepad, including its analog triggers. All input
// sources go through this function so that a PS tap cannot cancel a pull.
int psPublishPad() {
    ChiakiControllerState pad{};
    chiaki_controller_state_or(&pad, &physical, &touchControllers);
    pad.buttons |= rowPad.buttons | (padPressed ? CHIAKI_CONTROLLER_BUTTON_TOUCHPAD : 0);
    std::copy(std::begin(rowPad.touches), std::end(rowPad.touches), std::begin(pad.touches));
    pad.l2_state = std::max(pad.l2_state, xrLeft);
    pad.r2_state = std::max(pad.r2_state, xrRight);
    psMotion.put(pad);
    return chiaki_session_set_controller_state(&psSession, &pad);
}

// All fingers share one state, so each new one gets a number of its own. [x] and [y] are in the
// touchpad's 1920 by 1079 points, [x] below zero lifts the finger.
void psFinger(int& finger, int x, int y) {
    if (x < 0) {
        if (finger >= 0) chiaki_controller_state_stop_touch(&rowPad, finger);
        finger = -1;
        return;
    }
    const auto across = static_cast<uint16_t>(std::min(x, 1919)), down = static_cast<uint16_t>(std::clamp(y, 0, 1078));
    if (finger < 0) finger = chiaki_controller_state_start_touch(&rowPad, across, down);
    else chiaki_controller_state_set_touch_pos(&rowPad, finger, across, down);
}

// The session is open seconds before the console answers. PcGamepad.NOT_YET: ask again, nothing failed.
constexpr int kPadNotYet = -100;

int psPad(int op, int flags, int lt, int rt, int x, int y, int rx, int ry) {
    std::lock_guard<std::mutex> guard(psMutex);
    if (!psOpen) return -1;
    if (!psActive) return kPadNotYet;
    ChiakiControllerState pad{};
    chiaki_controller_state_set_idle(&pad);
    if (op == 2) {
        // Limelight D-pad, Start/Select, stick clicks, shoulders, Guide and ABXY.
        // Select is Create: the row under the picture has the touchpad, which no gamepad has.
        constexpr unsigned map[] = {6,7,4,5,12,13,10,11,8,9,15,14,0,1,2,3};
        for (unsigned i = 0; i < 16; ++i)
            if (flags & (1u << i)) pad.buttons |= 1u << map[i];
        pad.left_x = x;
        pad.left_y = -y;
        pad.right_x = rx;
        pad.right_y = -ry;
        pad.l2_state = lt;
        pad.r2_state = rt;
    }
    physical = pad;
    return psPublishPad();
}
}

// Called by the core for every packet of the picture, before its own receiver.
extern "C" void thru3d_picture_packet(ChiakiStreamConnection* connection, ChiakiTakionAVPacket* packet) {
    psPackets.packet(packet->frame_index, packet->units_in_frame_total);
    chiaki_video_receiver_av_packet(connection->video_receiver, packet);
}

// Called by the core for every sound packet, in place of its own receiver: that one hands over the new
// frame before the copies of the older ones and then finds the copies too old to use.
extern "C" void thru3d_sound_packet(ChiakiStreamConnection* connection, ChiakiTakionAVPacket* packet) {
    const unsigned unit = chiaki_takion_av_packet_audio_unit_size(packet);
    const unsigned source = chiaki_takion_av_packet_audio_source_units_count(packet);
    const unsigned fec = chiaki_takion_av_packet_audio_fec_units_count(packet);
    if (packet->codec != 5 || !unit || !source || packet->data_size != static_cast<size_t>(unit) * (source + fec)) return;
    if (psSink.frame_cb) psTrail.order.packet({packet->frame_index, packet->data, unit, source, fec},
        [](const uint8_t* data, size_t size) { psSink.frame_cb(const_cast<uint8_t*>(data), size, psSink.user); });
    auto receiver = connection->audio_receiver;
    if (receiver && receiver->packet_stats) chiaki_packet_stats_push_seq(receiver->packet_stats, packet->frame_index);
}

// A game made for the PS5 plays its vibration as a wave for the left and the right grip: 16-bit
// stereo at 3 kHz, ten milliseconds a packet. A VR controller only takes a strength.
extern "C" void thru3d_vibration_packet(ChiakiTakionAVPacket* packet) {
    const unsigned unit = chiaki_takion_av_packet_audio_unit_size(packet);
    if (!unit || packet->data_size < unit || unit < 4) return;
    ++psTrail.waves;
    psPadWave.packet(packet->data, unit, nowMs());
    int64_t sum[2]{};
    const unsigned samples = unit / 4;
    for (unsigned i = 0; i < samples; ++i) for (int side = 0; side < 2; ++side) {
        int16_t value;
        memcpy(&value, packet->data + i * 4 + side * 2, 2);
        sum[side] += std::abs(static_cast<int>(value));
    }
    int level[2];
    for (int side = 0; side < 2; ++side) level[side] = std::min<int>(255, static_cast<int>(sum[side] / samples) >> 6);
    psShakeNow = level[0] << 8 | level[1];
    psShakeAt = nowMs();
    int seen = psShake.load(), next;
    do next = std::max(seen >> 8, level[0]) << 8 | std::max(seen & 255, level[1]);
    while (!psShake.compare_exchange_weak(seen, next));
}

// Bit 16: a wave, one level for each hand. Otherwise the heavy and the light motor, 0..255 each, as
// heavy << 8 | light. A stop that got lost must not leave the controllers shaking.
API jint JNICALL PS(rumble)(JNIEnv*, jobject) {
    if (!psActive) return 0;
    const auto now = nowMs();
    const int strongest = psShake.exchange(0), latest = psShakeNow;
    if (now - psShakeAt < 150) {
        const int wave = std::max(strongest >> 8, latest >> 8) << 8 | std::max(strongest & 255, latest & 255);
        if (wave) return 1 << 16 | wave;
    }
    return now - psRumbleAt < 5000 ? psRumble.load() : 0;
}

// How PadWave turns a wave into a strength. To try others while somebody plays:
// setprop debug.vrpp.ps5.shake "2,15,100" (percent left out, exponent in tenths, percent of the result).
PadWave::Curve psCurve(int64_t now) {
    static PadWave::Curve curve;
    static int64_t next = 0;
    if (now < next) return curve;
    next = now + 1000;
    char value[PROP_VALUE_MAX]{};
    __system_property_get("debug.vrpp.ps5.shake", value);
    PadWave::Curve asked;
    if (sscanf(value, "%d,%d,%d", &asked.quiet, &asked.bend, &asked.gain) != 3 || asked.quiet < 0 || asked.quiet > 50 ||
        asked.bend < 5 || asked.bend > 40 || asked.gain < 0 || asked.gain > 400) asked = {};
    return curve = asked;
}

// The same for a gamepad connected to the headset: an even strength instead of the strongest moment, and
// as strong as the console's settings say. The VR controllers keep theirs, which the player is used to.
// Bits 16 to 23 keep how strong the wave itself was, for the record.
API jint JNICALL PS(padRumble)(JNIEnv*, jobject) {
    if (!psActive) return 0;
    const auto now = nowMs();
    const int look = psPadWave.look(now, psCurve(now)), wave = look & 0xffff;
    return (look & 0xff0000) |
        PadWave::both(wave ? wave : now - psRumbleAt < 5000 ? psRumble.load() : 0, psIntensity);
}

// What the console wants of the gamepad itself: the light bar's colour in the low 24 bits, valid with bit
// 24 set, and the vibration strength from bit 28 on.
API jint JNICALL PS(pad)(JNIEnv*, jobject) {
    const int light = psLight;
    return psIntensity << 28 | (light < 0 ? 0 : 1 << 24 | light);
}

// The sensors inside the gamepad: six numbers, see PadSensors. Any other count switches them off.
API void JNICALL PS(sensors)(JNIEnv* env, jobject, jfloatArray numbers, jlong us) {
    std::lock_guard<std::mutex> guard(psMutex);
    if (!psOpen || !psActive) return;
    std::array<float, 6> read{};
    if (numbers && env->GetArrayLength(numbers) == static_cast<jsize>(read.size())) {
        env->GetFloatArrayRegion(numbers, 0, read.size(), read.data());
        psSensors.put(read.data(), static_cast<uint32_t>(us), psRecentres, psMotion);
    } else {
        psSensors.stop();
        psMotion.on = false;
    }
    psPublishPad();
}

// The gamepad's own touchpad: whether it is pressed, and up to two fingers.
API void JNICALL PS(touchpad)(JNIEnv*, jobject, jboolean pressed, jint x, jint y, jint x2, jint y2) {
    std::lock_guard<std::mutex> guard(psMutex);
    if (!psOpen || !psActive) return;
    padPressed = pressed;
    psFinger(padFingers[0], x, y);
    psFinger(padFingers[1], x2, y2);
    psPublishPad();
}

API void JNICALL PS(refreshVideo)(JNIEnv*, jobject) {
    if (psActive) psRefresh.store(true);
}

API void JNICALL PS(xr)(JNIEnv*, jobject, jint buttons, jint lx, jint ly, jint rx, jint ry) {
    std::lock_guard<std::mutex> guard(psMutex);
    if (!psOpen || !psActive) return;
    // OpenXR reports positive Y up. Chiaki uses negative Y up.
    auto axis = [](int value) { return std::clamp(value, -32767, 32767); };
    touchControllers.buttons = buttons & 0x0fff;
    touchControllers.left_x = axis(lx);
    touchControllers.left_y = -axis(ly);
    touchControllers.right_x = axis(rx);
    touchControllers.right_y = -axis(ry);
    psPublishPad();
}

// Ten numbers, see PadMotion; any other count switches the sensors off. Returns how often games have
// asked to recentre so far, for the caller to notice a change, or -1 while the console is not there.
API jint JNICALL PS(motion)(JNIEnv* env, jobject, jfloatArray numbers) {
    std::lock_guard<std::mutex> guard(psMutex);
    if (!psOpen || !psActive) return -1;
    std::array<float, 10> read{};
    const jsize count = numbers ? env->GetArrayLength(numbers) : 0;
    if (count == static_cast<jsize>(read.size())) env->GetFloatArrayRegion(numbers, 0, count, read.data());
    psMotion.set(read.data(), count);
    psPublishPad();
    return psRecentres;
}

// The D-pad, and Options, Create, touchpad and PS: keys the VR controllers do not have, all that are down.
// The finger is at [x],[y] of the touchpad's 1920 by 1079 points, or nowhere when [x] is below zero.
API void JNICALL PS(special)(JNIEnv*, jobject, jint keys, jint x, jint y) {
    std::lock_guard<std::mutex> guard(psMutex);
    if (!psOpen || !psActive) return;
    rowPad.buttons = keys & 0xf0f0;
    psFinger(rowFinger, x, y);
    psPublishPad();
}

API jbyteArray JNICALL PS(triggers)(JNIEnv* env, jobject, jint left, jint right) {
    std::lock_guard<std::mutex> guard(psMutex);
    if (!psOpen || !psActive) return nullptr;
    if (xrLeft != left || xrRight != right) {
        xrLeft = std::clamp<int>(left, 0, 255);
        xrRight = std::clamp<int>(right, 0, 255);
        psPublishPad();
    }
    if (!xrLeft && !xrRight) return nullptr;
    std::lock_guard<std::mutex> snapshot(effectsLock);
    auto bytes = env->NewByteArray(effects.size());
    if (bytes) env->SetByteArrayRegion(bytes,0,effects.size(),reinterpret_cast<const jbyte*>(effects.data()));
    return bytes;
}

API jbyteArray JNICALL PS(pair)(JNIEnv* env, jobject, jstring ip, jbyteArray account, jint pin) {
    if (!psReady() || env->GetArrayLength(account) != 8 || pin < 0 || pin > 99999999) return nullptr;
    Utf host(env, ip);
    ChiakiRegistInfo info{};
    info.host = host.p;
    info.target = CHIAKI_TARGET_PS5_1;
    info.pin = pin;
    env->GetByteArrayRegion(account, 0, 8, reinterpret_cast<jbyte*>(info.psn_account_id));
    ChiakiRegist reg{};
    Registration result;
    if (chiaki_regist_start(&reg, &psLog, &info, registered, &result) != CHIAKI_ERR_SUCCESS) return nullptr;
    {
        std::unique_lock<std::mutex> lock(result.mutex);
        if (!result.finished.wait_for(lock, std::chrono::seconds(15), [&] { return result.done; }))
            chiaki_regist_stop(&reg);
    }
    chiaki_regist_fini(&reg);
    if (!result.success) return nullptr;
    auto out = env->NewByteArray(static_cast<jsize>(38 + result.name.size()));
    if (!out) return nullptr;
    env->SetByteArrayRegion(out, 0, 32, reinterpret_cast<jbyte*>(result.keys));
    env->SetByteArrayRegion(out, 32, 6, reinterpret_cast<jbyte*>(result.id));
    env->SetByteArrayRegion(out, 38, static_cast<jsize>(result.name.size()), reinterpret_cast<const jbyte*>(result.name.data()));
    return out;
}

API jboolean JNICALL PS(start)(JNIEnv* env, jobject, jstring ip, jbyteArray keys,
                                jint profile, jint fps, jint bitrate, jboolean hevc, jstring login) {
    std::lock_guard<std::mutex> guard(psMutex);
    if (!psReady() || active || psOpen || env->GetArrayLength(keys) != 32) return false;
    Utf host(env, ip);
    ChiakiConnectInfo info{};
    info.host = host.p;
    info.ps5 = true;
    info.enable_dualsense = psDualSense();
    // The console lowers the picture by the loss it is told. More than this is not passed on, as in chiaki-ng.
    info.packet_loss_max = .05;
    psRumble = 0;
    psTrail.rumbles = psTrail.waves = 0;
    psTrail.order.reset();
    psPackets.reset();
    psShake = psShakeNow = 0;
    psPadWave.reset();
    psIntensity = 1;
    psLight = -1;
    xrLeft = xrRight = 0;
    {
        std::lock_guard<std::mutex> snapshot(effectsLock);
        effects.fill(0);
    }
    env->GetByteArrayRegion(keys, 0, 16, reinterpret_cast<jbyte*>(info.regist_key));
    env->GetByteArrayRegion(keys, 16, 16, reinterpret_cast<jbyte*>(info.morning));
    auto& profileInfo = info.video_profile;
    chiaki_connect_video_profile_preset(&profileInfo,
        profile == 1 ? CHIAKI_VIDEO_RESOLUTION_PRESET_720p : profile == 5 ? CHIAKI_VIDEO_RESOLUTION_PRESET_540p :
        profile == 6 ? CHIAKI_VIDEO_RESOLUTION_PRESET_360p : CHIAKI_VIDEO_RESOLUTION_PRESET_1080p,
        fps == 30 ? CHIAKI_VIDEO_FPS_PRESET_30 : CHIAKI_VIDEO_FPS_PRESET_60);
    profileInfo.codec = hevc ? CHIAKI_CODEC_H265 : CHIAKI_CODEC_H264;
    profileInfo.bitrate = bitrate;
    video.failed = video.stage = video.received = video.displayed = video.audioFrames = 0;
    video.targetKbps = bitrate;
    video.psVideoBytes = 0;
    psRefresh = false;
    if (configureDecoder(hevc ? VIDEO_FORMAT_H265 : VIDEO_FORMAT_H264, profileInfo.width,
                  profileInfo.height, profileInfo.max_fps, true)) return false;
    if (chiaki_session_init(&psSession, &info, &psLog) != CHIAKI_ERR_SUCCESS) {
        cleanupVideo();
        return false;
    }
    chiaki_opus_decoder_init(&psAudio, &psLog);
    chiaki_opus_decoder_set_cb(&psAudio, [](uint32_t channels, uint32_t rate, void*) {
        psTrail.queue.stop();
        if (channels != 2) { video.failed = -403; return; }
        audio.output.start(rate);
        psTrail.queue.start([](const int16_t* pcm, size_t frames) {
            if (!audio.output.write(pcm, static_cast<int>(frames))) return false;
            ++video.audioFrames;
            return true;
        });
    }, [](int16_t* pcm, size_t frames, void*) {
        if (psAudio.audio_header.channels == 2) psTrail.queue.push(pcm, frames);
    }, nullptr);
    chiaki_opus_decoder_get_sink(&psAudio, &psSink);
    chiaki_session_set_audio_sink(&psSession, &psSink);
    chiaki_session_set_video_sample_cb(&psSession, psVideo, nullptr);
    chiaki_session_set_event_cb(&psSession, psEvent, nullptr);
    chiaki_controller_state_set_idle(&physical);
    chiaki_controller_state_set_idle(&touchControllers);
    psMotion.on = false;
    psSensors.stop();
    chiaki_controller_state_set_idle(&rowPad);
    rowFinger = padFingers[0] = padFingers[1] = -1;
    padPressed = false;
    Utf passcode(env, login);
    pendingPin = passcode.p;
    psOpen = chiaki_session_start(&psSession) == CHIAKI_ERR_SUCCESS;
    if (psOpen) psEcho.open(host.p);
    else {
        chiaki_session_fini(&psSession);
        psTrail.queue.stop();
        chiaki_opus_decoder_fini(&psAudio);
        cleanupVideo();
        audio.output.close();
    }
    return psOpen;
}

// Asks the console to go to rest mode, and waits up to [limit] ms for it to end the session, which is its
// only answer. Stopping right after asking would close the connection before the request is on its way.
API jboolean JNICALL PS(rest)(JNIEnv*, jobject, jint limit) {
    {
        std::lock_guard<std::mutex> guard(psMutex);
        if (!psOpen || !psActive || chiaki_session_goto_bed(&psSession) != CHIAKI_ERR_SUCCESS) return false;
    }
    for (const auto until = nowMs() + limit; !video.failed && nowMs() < until;)
        std::this_thread::sleep_for(std::chrono::milliseconds(50));
    return video.failed != 0;
}

API void JNICALL PS(stop)(JNIEnv*, jobject) {
    std::lock_guard<std::mutex> guard(psMutex);
    if (!psOpen) return;
    chiaki_session_stop(&psSession);
    chiaki_session_join(&psSession);
    chiaki_session_fini(&psSession);
    pendingPin.clear();
    psOpen = psActive = false;
    psEcho.close();
    xrLeft = xrRight = psRumble = 0;
    psTrail.queue.stop();
    chiaki_opus_decoder_fini(&psAudio);
    audio.output.close();
    cleanupVideo();
}
