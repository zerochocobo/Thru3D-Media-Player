#include "../../native/mpv/video_output_policy.h"
#include "../../native/mpv/network_read_policy.h"
#undef NDEBUG // This executable's checks must also run in Release configurations.
#include <cassert>
#include <array>
#include <iostream>

static void check_decoder_slots() {
    using Phase = quest::SourceSlotPhase;
    struct Slot { Phase phase; uint64_t token; bool image; bool complete; };
    std::array<Slot, 7> slots{{
        {Phase::ready, 8, true, false}, {Phase::ready, 9, true, true},
        {Phase::acquired, 10, true, false}, {Phase::ready, 11, true, false},
        {Phase::ready, 7, false, true}, {Phase::acquired, 3, true, false},
        {Phase::retiring, 4, true, false}
    }};
    assert(quest::retire_superseded_decoder_images(slots, 10) == 2);
    assert(slots[0].phase == Phase::retiring && slots[1].phase == Phase::retiring);
    assert(slots[2].phase == Phase::acquired && slots[3].phase == Phase::ready);
    assert(slots[4].phase == Phase::ready && slots[5].phase == Phase::acquired);
    assert(quest::retire_superseded_decoder_images(slots, 10) == 0);

    bool waiting = false;
    auto complete = [](const Slot& slot) { return slot.complete; };
    // The RGBA slot is writable in producer command order. All claimed/retiring slots stay reserved.
    assert(quest::writable_source_slot(slots, complete, waiting) == &slots[4] && !waiting);
    slots[4].phase = Phase::rendering;
    for (int poll = 0; poll < 30; ++poll) {
        assert(quest::writable_source_slot(slots, complete, waiting) == nullptr && waiting);
        assert(slots[3].phase == Phase::ready && slots[3].image);
    }
    slots[3].complete = true;
    assert(quest::writable_source_slot(slots, complete, waiting) == &slots[3] && !waiting);
    // A consumer can take that image while the producer waits; the next poll reselects.
    slots[3].phase = Phase::acquired;
    assert(quest::writable_source_slot(slots, complete, waiting) == nullptr && !waiting);
    slots[1] = {Phase::free, 9, false, true};
    assert(quest::writable_source_slot(slots, complete, waiting) == &slots[1] && !waiting);

    // A close that interrupted a fence wait also drains the newest unclaimed image.
    slots[3] = {Phase::ready, 11, true, false};
    assert(quest::retire_superseded_decoder_images(slots, 12) == 1);
    assert(slots[3].phase == Phase::retiring && slots[3].image);
    assert(slots[2].phase == Phase::acquired);
}

static void check_forward_keyframe_seek() {
    using quest::forward_keyframe_seek;
    // 8K VR: a 3 s skip from 100 s becomes "3 s from MPV's clock", rounded forward by MPV.
    auto seek = forward_keyframe_seek(103000, true, 100.0, true, 600.0);
    assert(seek.relative && seek.seconds > 2.999 && seek.seconds < 3.001);
    // MPV's clock still on the last requested time, at or past this target: move on anyway.
    seek = forward_keyframe_seek(103000, true, 103.0, true, 600.0);
    assert(seek.relative && seek.seconds == 0.001);
    seek = forward_keyframe_seek(103000, true, 105.0, true, 600.0);
    assert(seek.relative && seek.seconds == 0.001);
    // Near the end there may be no later keyframe for a forward seek to find.
    seek = forward_keyframe_seek(591000, true, 588.0, true, 600.0);
    assert(!seek.relative && seek.seconds == 591.0);
    assert(forward_keyframe_seek(590000, true, 587.0, true, 600.0).relative);
    // Without MPV's clock or the duration it stays the absolute keyframe seek.
    assert(!forward_keyframe_seek(103000, false, 0.0, true, 600.0).relative);
    assert(!forward_keyframe_seek(103000, true, 100.0, false, 0.0).relative);
    assert(!forward_keyframe_seek(103000, true, -1.0, true, 600.0).relative);
    assert(!forward_keyframe_seek(103000, true, 100.0, true, 0.0).relative);
}

// audio ahead of the video keeps arriving past the 15 s output wait.
static void check_leading_audio_wait() {
    using Wait = quest::LeadingAudioWait;
    Wait wait;
    assert(!wait.grew(0.0));      // The first reading is only a baseline.
    assert(wait.grew(60.0));
    assert(!wait.grew(60.0));     // A stopped read is not progress.
    assert(!wait.grew(-1.0) && !wait.grew(0.0 / 0.0));
    assert(wait.grew(120.0));
    // Seconds since the load: the wait restarts from each growth, never past the limit.
    assert(Wait::extended(15, 14, 120, 15) == 29);
    assert(Wait::extended(29, 10, 120, 15) == 29); // Never shortened.
    assert(Wait::extended(110, 110, 120, 15) == 120);
    assert(Wait::extended(120, 130, 120, 15) == 120);
}

// the search for a resume position keeps seeking a remote file.
static void check_opening_seek_wait() {
    quest::OpeningSeekWait seeks;
    assert(!seeks.searching() && !seeks.searching() && !seeks.searching()); // A resume and an index read.
    assert(seeks.searching() && seeks.searching());
    seeks.reset();
    assert(!seeks.searching());
    using Wait = quest::LeadingAudioWait;
    constexpr int limit = quest::OpeningSeekWait::limit_seconds, wait = quest::OpeningSeekWait::wait_seconds;
    assert(Wait::extended(15, 14, limit, wait) == 29);  // Follows the latest seek...
    assert(Wait::extended(55, 50, limit, wait) == 60);  // ...but ends a minute after the load.
}

// a 503 to the opening request is asked again once, unless the headset's own relay said it.
static void check_busy_server_retry() {
    quest::BusyServerRetry direct;
    assert(!direct.take(404, false, "http://192.0.2.8:8200/film.mp4"));
    assert(!direct.take(503, true, "http://192.0.2.8:8200/film.mp4")); // Already open: not an opening refusal.
    assert(direct.take(503, false, "http://192.0.2.8:8200/film.mp4"));
    assert(!direct.take(503, false, "http://192.0.2.8:8200/film.mp4")); // The second refusal is the answer.
    quest::BusyServerRetry other;
    for (const char* address : {"http://127.0.0.1:41000/lease/film.mkv", "http://localhost/film.mkv", "http://[::1]:80/film.mkv",
                                "/storage/emulated/0/film.mkv", "fd://12"})
        assert(!other.take(503, false, address));
    assert(other.take(503, false, "https://media.example/film.mkv"));
    quest::BusyServerRetry replaced; // a newer request took the stream's place on the server.
    assert(!replaced.take(409, false, "http://127.0.0.1:41000/lease/film.mkv"));
    assert(replaced.take(409, false, "http://192.0.2.8:8200/live.ts") && !replaced.take(409, false, "http://192.0.2.8:8200/live.ts"));
}

// A server that closes without sending anything is asked twice more, further apart each time.
static void check_cut_answer_retry() {
    quest::CutAnswerRetry cut;
    const char* address = "http://192.0.2.6:8018/file?id=1";
    assert(cut.pause_ms(false, false, address) == 0 && cut.pause_ms(true, true, address) == 0);
    assert(cut.pause_ms(true, false, "http://127.0.0.1:41000/lease/film.mkv") == 0 && cut.pause_ms(true, false, "/sdcard/film.mp4") == 0);
    assert(cut.pause_ms(true, false, address) == 1000 && cut.pause_ms(true, false, address) == 2000);
    assert(cut.pause_ms(true, false, address) == 0);
}

// Bytes in batches two seconds apart, next to nothing buffered.
static void check_arriving_data_wait() {
    const double unknown = 0.0 / 0.0;
    quest::ArrivingDataWait wait;
    assert(!wait.arriving(-1, 0.0) && !wait.arriving(4096, 0.0)); // The first count is only a baseline.
    assert(wait.arriving(20000, 0.0) && wait.arriving(30000, unknown) && wait.arriving(40000, -1.0));
    assert(!wait.arriving(40000, 0.0));  // Between batches: nothing new, and nothing shortens the wait.
    assert(wait.arriving(60000, 1.9));
    assert(!wait.arriving(900000, 2.0)); // Buffered and still no picture: the decoder's trouble, not the network's.
    assert(!wait.arriving(-1, 0.0) && wait.arriving(900001, 0.5));
    quest::ArrivingDataWait direct;      // Not read through the relay: nobody counts, nothing changes.
    for (int i = 0; i < 5; ++i) assert(!direct.arriving(-1, 0.0));
    using Wait = quest::LeadingAudioWait;
    constexpr int limit = quest::ArrivingDataWait::limit_seconds, each = quest::ArrivingDataWait::wait_seconds;
    assert(Wait::extended(15, 13, limit, each) == 28 && Wait::extended(55, 50, limit, each) == 60);
}

int main() {
    // A saved loop keeps the pictures before its A hidden: a jump to a keyframe near its start would show them.
    assert(quest::jumps_exactly(true, 50000, false) && !quest::jumps_exactly(false, 0, false));
    assert(quest::jumps_exactly(false, 0, true) && quest::jumps_exactly(false, 9999, true) && !quest::jumps_exactly(false, 10000, true));
    check_decoder_slots();
    check_cut_answer_retry();
    check_arriving_data_wait();
    check_forward_keyframe_seek();
    check_leading_audio_wait();
    check_opening_seek_wait();
    check_busy_server_retry();
    // A frame just before zero is shown at zero instead of being refused.
    // a transport stream opened from the beginning; a resume point still needs its seek.
    assert(quest::reads_from_first_packet("mpegts", 0) && !quest::reads_from_first_packet("mpegts", 1500));
    assert(!quest::reads_from_first_packet("mov,mp4,m4a,3gp,3g2,mj2", 0) && !quest::reads_from_first_packet("hls", 0) &&
           !quest::reads_from_first_packet("", 0));
    assert(quest::shown_pts_us(-66733) == 0 && quest::shown_pts_us(0) == 0 && quest::shown_pts_us(33367) == 33367);
    assert(quest::shown_position(-0.066733) == 0.0 && quest::shown_position(291.9) == 291.9);
    // A seek read with the old playing intent still arms; Godot's pause follows it.
    auto retry = quest::SeekFrameRetry::arm(72199, false, 4, false, true);
    assert(retry.floor == 4);
    assert(quest::SeekFrameRetry::arm(72199, false, 4, true, true).floor == 0); // The layer keeps its own frame.
    assert(quest::SeekFrameRetry::arm(72199, false, 4, false, false).floor == 0); // Software frames are not mapped.
    assert(!retry.ready(4, 3, 4, 2000000)); // Waiting for the seek's restart, even after a mapping failure.
    retry.restarted(2000000);
    retry.restarted(2250000); // Another restart notification does not move the deadline.
    assert(!retry.ready(4, 3, 4, 2499999));
    assert(retry.ready(4, 3, 4, 2500000) && retry.position_ms == 72199 && !retry.exact);
    assert(retry.may_issue(false, false, 4, 3, 4, 2500000)); // Paused by the time the retry is due.
    assert(!retry.may_issue(true, false, 4, 3, 4, 2500000)); // Playing decodes fresh frames instead.
    assert(!retry.may_issue(false, true, 4, 3, 4, 2500000)); // A queued user seek replaces the retry.
    assert(!retry.ready(4, 4, 4, 2500000)); // A fresh native frame supersedes the lost one.
    assert(!retry.ready(4, 3, 3, 2500000)); // A failure from a prior seek cannot arm this one.
    assert(!retry.ready(5, 3, 4, 2500000)); // A newer seek supersedes the retry.
    retry = {};
    assert(!retry.ready(5, 3, 5, 3500000)); // The internal retry cannot arm another retry.
    quest::FrameStepWatch step;
    assert(!step.active() && !step.poll(false, true, 5000000)); // Ordinary playback is never touched.
    step.issue(1000000);
    assert(step.active() && !step.poll(false, false, 1010000)); // Still on its way to the next frame.
    assert(!step.poll(true, false, 1050000) && !step.active()); // MPV paused again by itself.
    step.issue(1000000);
    assert(step.poll(false, true, 1010000) && !step.active()); // Out of data: pause rather than play on later.
    step.issue(1000000);
    assert(!step.poll(false, false, 2999999) && step.poll(false, false, 3000000) && !step.active());
    step.issue(0);
    assert(step.active()); step.cancel(); assert(!step.active() && !step.poll(false, true, 9000000));
    using quest::layer_video_chain_failed;
    const auto failure = "Could not initialize video chain.\n";
    assert(layer_video_chain_failed(true, false, true, "cplayer", failure));
    assert(!layer_video_chain_failed(false, false, true, "cplayer", failure));
    assert(!layer_video_chain_failed(true, true, true, "cplayer", failure));
    assert(!layer_video_chain_failed(true, false, false, "cplayer", failure));
    assert(!layer_video_chain_failed(true, false, true, "ad", failure));
    assert(!layer_video_chain_failed(true, false, true, "cplayer", "audio output initialization failed"));
    assert(!layer_video_chain_failed(true, false, true, "vd", "Failed to create CUDA device"));
    assert(!layer_video_chain_failed(true, false, true, "cplayer", "Video: no video"));
    quest::NetworkSeekPattern normal;
    assert(!normal.observe(0, 29000000000ULL));
    assert(!normal.observe(29000004096ULL, 48));
    for (int i = 0; i < 100; ++i) assert(!normal.observe(i * 32000, i * 32000 + 4096));
    quest::NetworkSeekPattern broken;
    for (int i = 0; i < 7; ++i) assert(!broken.observe(i % 2 ? 116000000 : 48000, i % 2 ? 48000 : 116000000));
    assert(broken.observe(116000000, 48000));
    quest::NetworkSeekPattern forward;
    for (uint64_t i = 0; i < 20; ++i) assert(!forward.observe(i * 100000000, (i + 1) * 100000000));
    for (uint64_t span : {512ULL, 8192ULL, 4ULL * 1024 * 1024}) {
        quest::NetworkSeekPattern small;
        for (int i = 0; i < 7; ++i) assert(!small.observe(i % 2 ? span : 0, i % 2 ? 0 : span));
        assert(small.observe(span, 0));
    }
    quest::NetworkSeekPattern stationary;
    for (int i = 0; i < 20; ++i) assert(!stationary.observe(100, 100));
    quest::NetworkSeekPattern after_jump;
    for (int i = 0; i < 7; ++i) assert(!after_jump.observe(i % 2 ? 4096 : 0, i % 2 ? 0 : 4096));
    after_jump = quest::NetworkSeekPattern{};
    for (int i = 0; i < 7; ++i) assert(!after_jump.observe(i % 2 ? 4096 : 0, i % 2 ? 0 : 4096));
    assert(after_jump.observe(4096, 0));
    std::cout << "Video output/network seek policy checks passed\n";
}
