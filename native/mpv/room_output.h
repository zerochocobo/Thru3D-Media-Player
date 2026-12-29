#pragma once
#include <memory>
#include "room_stage.h"

namespace quest::audio {

// Which way the viewer's head is turned against the film on show, and against the scene the music plays in.
inline const std::shared_ptr<HeadTurn> film_turn = std::make_shared<HeadTurn>(), music_turn = std::make_shared<HeadTurn>();

// The rooms of the players that are open, by the number mpv knows them by (mpv_quest_capture_owner).
class RoomOutputs {
public:
    // Nothing when this mpv cannot do it. Before the player loads anything.
    static std::shared_ptr<Stage> open(uint64_t owner, std::shared_ptr<const HeadTurn> turn);
    static void close(uint64_t owner);
    static std::shared_ptr<Stage> find(uint64_t owner);
    // Whose ears every room plays for from now on, also those playing (EarMap::kEveryone), and what to try someone's
    // with (ears_round). Either takes up to a few tenths of a second.
    static void ears(int whose);
    static std::vector<int16_t> knocks(int whose);
};
} // namespace quest::audio
