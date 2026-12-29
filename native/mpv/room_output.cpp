// Its own file so that it is optimized in ordinary Debug builds as well: this runs on the sound callback.
#include "room_output.h"
#include <dlfcn.h>
#include <mpv/quest_room.h>
#include <time.h>
#include <unordered_map>

namespace quest::audio {
namespace {
struct Open { std::mutex mutex; std::unordered_map<uint64_t, std::shared_ptr<Stage>> stages; };
Open& all() { static auto* open = new Open; return *open; }

struct Playing { Room room; std::shared_ptr<Stage> stage; };
int64_t now_ns() { timespec now{}; clock_gettime(CLOCK_MONOTONIC, &now); return now.tv_sec * 1000000000ll + now.tv_nsec; }

int open_room(uint64_t owner, const char* layout, void** room, int* delay) {
    const auto stage = RoomOutputs::find(owner);
    if (!stage) return QUEST_MPV_ROOM_ORDINARY;
    try {
        auto plan = stage->open(layout ? layout : "");
        if (!plan) return QUEST_MPV_ROOM_STEREO;
        *room = new Playing{Room(std::move(*plan), stage->turn), stage}; *delay = Room::kDelay;
        return QUEST_MPV_ROOM_RENDER;
    } catch (const std::exception&) { stage->closed(); return QUEST_MPV_ROOM_STEREO; }
}
void render(void* room, const float* in, int frames, float* out, float* recorded) {
    auto& playing = *static_cast<Playing*>(room);
    const auto before = now_ns();
    playing.room.render(in, frames, out, recorded);
    playing.stage->worked(now_ns() - before, frames);
}
void reset(void* room) { static_cast<Playing*>(room)->room.reset(); }
void close_room(void* room) { auto* playing = static_cast<Playing*>(room); playing->stage->closed(); delete playing; }

bool supported() {
    static const bool ready = [] {
        const auto version = reinterpret_cast<decltype(&mpv_quest_room_api_version)>(dlsym(RTLD_DEFAULT, "mpv_quest_room_api_version"));
        const auto provide = reinterpret_cast<decltype(&mpv_quest_room_provide)>(dlsym(RTLD_DEFAULT, "mpv_quest_room_provide"));
        if (!version || !provide || version() != QUEST_MPV_ROOM_API_VERSION) return false;
        static const quest_room_api api{open_room, render, reset, close_room};
        provide(&api);
        return true;
    }();
    return ready;
}
} // namespace

std::shared_ptr<Stage> RoomOutputs::open(uint64_t owner, std::shared_ptr<const HeadTurn> turn) {
    if (!owner || !supported()) return nullptr;
    auto stage = std::make_shared<Stage>(std::move(turn));
    std::lock_guard<std::mutex> lock(all().mutex);
    all().stages[owner] = stage;
    return stage;
}
void RoomOutputs::close(uint64_t owner) { std::lock_guard<std::mutex> lock(all().mutex); all().stages.erase(owner); }
std::shared_ptr<Stage> RoomOutputs::find(uint64_t owner) {
    std::lock_guard<std::mutex> lock(all().mutex);
    const auto found = all().stages.find(owner);
    return found == all().stages.end() ? nullptr : found->second;
}
void RoomOutputs::ears(int whose) { EarMap::choose(whose); }
std::vector<int16_t> RoomOutputs::knocks(int whose) { return ears_round(whose); }
} // namespace quest::audio
