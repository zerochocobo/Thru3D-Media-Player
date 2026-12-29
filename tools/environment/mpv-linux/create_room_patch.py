"""Writes native/mpv/patches/0018-mpv-room-sound.patch and its manifest.

    create_room_patch.py AO_AAUDIO_C F_SWRESAMPLE_C

The two files as they are in the mpv tree with 0005 and 0014 but without 0018. Run it again when
native/mpv/include/mpv/quest_room.h changes, then rebuild and export the library."""
import difflib, hashlib, json, sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3]; D=ROOT/'native/mpv/patches'; N='audio/out/ao_aaudio.c'
sha=lambda b: hashlib.sha256(b).hexdigest()
before=Path(sys.argv[1]).read_bytes().decode()
want=json.loads((D/'aaudio-clock-manifest.json').read_text())['patched_files_sha256'][N]
if sha(before.encode())!=want: raise SystemExit('not the 0005 source: '+sha(before.encode()))
s=before
def rep(a,b):
    global s
    if s.count(a)!=1: raise SystemExit(('count',s.count(a),a[:70]))
    s=s.replace(a,b)
rep('#include "mpv/quest_capture.h"\n','#include "mpv/quest_capture.h"\n#include "mpv/quest_room.h"\n')
rep('''    int32_t capture_xruns;

''','''    int32_t capture_xruns;

    // Every channel of the track goes to the player's room, which gives back two (quest_room.h).
    const struct quest_room_api *room_api;
    void *room;
    int room_delay;
    float *room_in, *room_kept;

''')
rep('''static bool load_lib_functions(struct ao *ao)
''','''static _Atomic(const struct quest_room_api *) quest_room_provided;
MPV_EXPORT uint32_t mpv_quest_room_api_version(void) { return QUEST_MPV_ROOM_API_VERSION; }
MPV_EXPORT void mpv_quest_room_provide(const struct quest_room_api *api) { atomic_store(&quest_room_provided, api); }

// Frames of every channel read at a time.
#define ROOM_FRAMES 256

static void leave_room(struct ao *ao)
{
    struct priv *p = ao->priv;
    if (p->room)
        p->room_api->close(p->room);
    p->room = NULL;
    p->room_delay = 0;
    TA_FREEP(&p->room_in);
    TA_FREEP(&p->room_kept);
}

// Asks the player what this output is to be. mpv offers the track's own channels, so without a room
// they are mixed to stereo by the converter in front of us, as if that had been asked for.
static void enter_room(struct ao *ao)
{
    struct priv *p = ao->priv;
    p->room_api = atomic_load(&quest_room_provided);
    if (!p->room_api || !af_fmt_is_pcm(ao->format))
        return;
    int answer = p->room_api->open(atomic_load(&ao->global->quest_capture_id),
                                   mp_chmap_to_str(&ao->channels), &p->room, &p->room_delay);
    if (answer == QUEST_MPV_ROOM_RENDER) {
        p->room_in = talloc_array(p, float, ROOM_FRAMES * ao->channels.num);
        p->room_kept = talloc_array(p, float, ROOM_FRAMES * 2);
        ao->samplerate = QUEST_MPV_ROOM_RATE;
        ao->format = AF_FORMAT_FLOAT;
    } else if (answer == QUEST_MPV_ROOM_STEREO) {
        ao->channels = (struct mp_chmap)MP_CHMAP_INIT_STEREO;
    }
    MP_VERBOSE(ao, "Thru3D room: %d\\n", answer);
}

static bool load_lib_functions(struct ao *ao)
''')
rep('''#define MAX_TIMESTAMP_PROJECTION_NS INT64_C(200000000)

''','''// What the device and a recording get.
static int heard_channels(struct ao *ao)
{
    struct priv *p = ao->priv;
    return p->room ? 2 : ao->channels.num;
}

// The room turns with the head, so each piece is worked out only now.
static void play_room(struct ao *ao, float *data, int nframes, int64_t end_time, int64_t written)
{
    struct priv *p = ao->priv;
    for (int done = 0; done < nframes;) {
        int count = MPMIN(nframes - done, ROOM_FRAMES);
        void *in = p->room_in;
        ao_read_data(ao, &in, count, end_time -
            MP_TIME_S_TO_NS(nframes - done - count) / ao->samplerate, NULL, true, true);
        p->room_api->render(p->room, p->room_in, count, data + done * 2, p->room_kept);
        mpv_quest_capture_audio_feed(atomic_load(&ao->global->quest_capture_id), p->room_kept, count,
            ao->samplerate, 2, 1, written + done, 0);
        done += count;
    }
}

#define MAX_TIMESTAMP_PROJECTION_NS INT64_C(200000000)

''')
rep('''    end_time += MP_TIME_S_TO_NS(written - (played + p->discarded)) / ao->samplerate;
''','''    end_time += MP_TIME_S_TO_NS(written - (played + p->discarded) + p->room_delay) / ao->samplerate;
''')
rep('''    ao_read_data(ao, &data, nframes, end_time, NULL, true, true);
    mpv_quest_capture_audio_feed''','''    if (p->room) {
        play_room(ao, data, nframes, end_time, written);
        return AAUDIO_CALLBACK_RESULT_CONTINUE;
    }
    ao_read_data(ao, &data, nframes, end_time, NULL, true, true);
    mpv_quest_capture_audio_feed''')
n=s.count('ao->samplerate, ao->channels.num,'); assert n==7,n
s=s.replace('ao->samplerate, ao->channels.num,','ao->samplerate, heard_channels(ao),')
rep('''        p->stream = NULL;
    }

    if (p->lib_handle) {''','''        p->stream = NULL;
    }
    leave_room(ao);

    if (p->lib_handle) {''')
rep('''    aaudio_result_t result;
    AAudioStreamBuilder *builder;

    if ((result''','''    aaudio_result_t result;
    AAudioStreamBuilder *builder;

    enter_room(ao);
    void (*set_channels)(AAudioStreamBuilder *, int32_t) = dlsym(p->lib_handle, "AAudioStreamBuilder_setChannelCount");

open:
    if ((result''')
rep('''               p->AAudio_convertResultToText(result));
        return -1;
    }

    aaudio_format_t format;
''','''               p->AAudio_convertResultToText(result));
        leave_room(ao);
        return -1;
    }

    aaudio_format_t format;
''')
rep('''    if (p->device_api >= 32) {
        uint8_t i = 0;
        struct mp_chmap channels = ao->channels;
''','''    if (p->room) {
        if (set_channels)
            set_channels(builder, 2);
        result = p->AAudioStreamBuilder_openStream(builder, &p->stream);
        if (result < 0 || p->AAudioStream_getChannelCount(p->stream) != 2) {
            MP_WARN(ao, "No stereo output for the room: %s\\n", p->AAudio_convertResultToText(result));
            if (result >= 0)
                p->AAudioStream_close(p->stream);
            p->stream = NULL;
            p->AAudioStreamBuilder_delete(builder);
            leave_room(ao);
            ao->channels = (struct mp_chmap)MP_CHMAP_INIT_STEREO;
            goto open;
        }
    } else if (p->device_api >= 32) {
        uint8_t i = 0;
        struct mp_chmap channels = ao->channels;
''')
rep('''    if (p->device_api < 32) {
        int32_t''','''    if (p->device_api < 32 && !p->room) {
        int32_t''')
rep('''               p->AAudio_convertResultToText(result));
        return ao_request_reload(ao);
    }
}

#define OPT_BASE_STRUCT''','''               p->AAudio_convertResultToText(result));
        return ao_request_reload(ao);
    }
    if (p->room)
        p->room_api->reset(p->room);
}

#define OPT_BASE_STRUCT''')
# The error exit of init().
rep('''    p->AAudioStreamBuilder_delete(builder);
    return -1;
}''','''    p->AAudioStreamBuilder_delete(builder);
    leave_room(ao);
    return -1;
}''')
header=(ROOT/'native/mpv/include/mpv/quest_room.h').read_bytes().decode().replace('\r\n','\n')
H='include/mpv/quest_room.h'
R='filters/f_swresample.c'
rbefore=Path(sys.argv[2]).read_bytes().decode()
if sha(rbefore.encode())!=json.loads((D/'stereo-peak-manifest.json').read_text())['patched_files_sha256'][R]: raise SystemExit('not the 0014 converter')
old='''    mp_chmap_to_av_layout_custom(&in_layout, &map_in);
'''
assert rbefore.count(old)==1
rs=rbefore.replace(old,'''    // The same channels on both sides stay as they are. Unspecified, libswresample would guess an order
    // for the input that differs from the made-up one of the output, and mix one into the other.
    if (mp_chmap_is_unknown(&map_in)) {
        mp_chmap_to_av_layout(&in_layout, &in_lavc);
    } else {
        mp_chmap_to_av_layout_custom(&in_layout, &map_in);
    }
''')
patch=''.join(difflib.unified_diff(before.splitlines(True),s.splitlines(True),'a/'+N,'b/'+N,n=3))
patch+=''.join(difflib.unified_diff(rbefore.splitlines(True),rs.splitlines(True),'a/'+R,'b/'+R,n=3))
patch+=''.join(difflib.unified_diff([],header.splitlines(True),'/dev/null','b/'+H,n=3))
(D/'0018-mpv-room-sound.patch').write_bytes(patch.encode())
rec={'purpose':'Every channel of a track handed to the player inside the AAudio callback, so that surround sound follows the head without the queue delay; the converter leaves equal layouts alone',
 'base_files_sha256':{N:sha(before.encode()),R:sha(rbefore.encode())},'patched_files_sha256':{N:sha(s.encode()),R:sha(rs.encode()),H:sha(header.encode())},'patch_sha256':sha(patch.encode())}
(D/'room-sound-manifest.json').write_text(json.dumps(rec,indent=2)+'\n',newline='\n')
print(patch.count('\n'),rec['patch_sha256'])
