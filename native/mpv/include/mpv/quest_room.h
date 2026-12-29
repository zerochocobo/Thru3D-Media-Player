/* Private ABI: the player turns the speakers of a track into sound for two ears inside the
 * device callback, the last place before the device where it still follows the head. */
#ifndef QUEST_MPV_ROOM_H
#define QUEST_MPV_ROOM_H
#include <stdint.h>
#include "client.h"
#ifdef __cplusplus
extern "C" {
#endif
#define QUEST_MPV_ROOM_API_VERSION 1u
#define QUEST_MPV_ROOM_RATE 48000
/* Answers of open(). */
#define QUEST_MPV_ROOM_ORDINARY 0 /* not a player that asked for this: open what mpv wants */
#define QUEST_MPV_ROOM_STEREO 1   /* mpv mixes the track to stereo itself */
#define QUEST_MPV_ROOM_RENDER 2   /* *room takes every channel, as float at QUEST_MPV_ROOM_RATE */
struct quest_room_api {
    /* While an output is opened, not on its callback. owner is mpv_quest_capture_owner(),
     * layout is mpv's name for the channels, delay the frames that render() is behind. */
    int (*open)(uint64_t owner, const char *layout, void **room, int *delay);
    /* On the device callback: never waits, allocates or calls mpv. in is interleaved; out is
     * what the ears get, recorded the same moment as plain stereo that does not turn. */
    void (*render)(void *room, const float *in, int frames, float *out, float *recorded);
    /* The device was flushed. render() is not running. */
    void (*reset)(void *room);
    /* The device is closed or was never opened. */
    void (*close)(void *room);
};
MPV_EXPORT uint32_t mpv_quest_room_api_version(void);
/* Once for the process, before the first player opens. The table is kept, not copied. */
MPV_EXPORT void mpv_quest_room_provide(const struct quest_room_api *api);
#ifdef __cplusplus
}
#endif
#endif
