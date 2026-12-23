/* Private C boundary of Thru3D-Stereo.dll: containers and decoders with two coded views.
 * Plain types only. The player keeps its own FFmpeg for everything else, so no
 * FFmpeg structure, enum value or allocation crosses this line. LGPL-2.1-or-later. */
#ifndef THRU3D_STEREO_API_H
#define THRU3D_STEREO_API_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

#define T3_API_VERSION 2
#define T3_NO_TIME INT64_MIN
#define T3_AGAIN (-11)   /* feed another packet */
#define T3_END (-2)      /* end of file, or the decoder is drained */

typedef struct T3Stereo T3Stereo;

/* request. T3_DISC_2D: the title with one eye, on the same clock. */
enum { T3_AUTO = 0, T3_FS3D_LEFT = 1, T3_FS3D_RIGHT = 2, T3_DISC = 3, T3_DISC_2D = 4 };
/* found. A disc's title without a second eye is only read here: the caller decodes it. */
enum { T3_KIND_MVC = 1, T3_KIND_MVHEVC = 2, T3_KIND_FS3D = 3, T3_KIND_TITLE = 4 };
enum { T3_VIDEO = 0, T3_AUDIO = 1, T3_SUBTITLE = 2, T3_OTHER = 3 };
enum { T3_PACKET_KEY = 1, T3_PACKET_CORRUPT = 2 };

/* read: bytes, 0 at the end, negative on failure. seek: whence 0/1/2, or 65536 for the size. */
typedef struct T3Open {
    int size;                 /* sizeof(T3Open) */
    int request;              /* T3_AUTO ... */
    int playlist;             /* T3_DISC: title to play, -1 the longest */
    int threads;              /* 0: chosen here */
    void *opaque;
    int (*read)(void *, uint8_t *, int);
    int64_t (*seek)(void *, int64_t, int);
    int (*cancelled)(void *);
} T3Open;

typedef struct T3Info {
    int kind, streams, video;
    int width, height;        /* the full side-by-side picture, left eye first */
    int fps_num, fps_den;     /* stereo pictures, not coded frames */
    int64_t start, duration;  /* microseconds */
    int seekable;
    /* What the camera wrote beside the pictures; 0 when it did not. */
    int baseline_um, fov_millidegrees, has_disparity, disparity_ppm;
    char container[32];
} T3Info;

typedef struct T3Stream {
    int type, id, disposition;
    char codec[32];           /* FFmpeg codec descriptor name */
    char format[24];          /* sample or pixel format name */
    int tb_num, tb_den;
    int64_t start, duration, bit_rate, frames;
    const uint8_t *extra; int extra_size;
    int profile, level, coded_bits, raw_bits;
    int width, height, sar_num, sar_den, fps_num, fps_den;
    int range, primaries, transfer, matrix, chroma; /* ISO/IEC 23091 code points */
    int rate, channels, block_align, frame_size, initial_padding, trailing_padding, seek_preroll;
    char layout[64];          /* av_channel_layout_describe */
    unsigned tag;
} T3Stream;

typedef struct T3Packet {
    int stream, size, flags;
    const uint8_t *data;
    int64_t pts, dts, duration, position;
    const uint8_t *note; int note_size;  /* AV_PKT_DATA_STRINGS_METADATA */
    const uint8_t *skip; int skip_size;  /* AV_PKT_DATA_SKIP_SAMPLES */
} T3Packet;

/* Dolby Vision values a picture needs before it can be shown, as its RPU states them. */
typedef struct T3Dolby {
    int profile, full_range, depth, denominator;
    struct {
        int pivots, pivot[9];
        int mixed[8], order[8];         /* a polynomial, or MMR */
        int64_t constant[8], factor[8][3][7]; /* a polynomial's coefficients in [0] */
    } curve[3];
    int matrix[9][2], offset[3][2], lms[9][2];
} T3Dolby;

typedef struct T3Picture {
    void *handle;             /* t3_release */
    uint8_t *data[4]; int stride[4];
    char format[24];
    int width, height, key;
    int64_t pts, dts, duration; /* the video stream's time base */
    int range, primaries, transfer, matrix, chroma;
    const T3Dolby *dolby;       /* NULL without one; until the next t3_receive */
} T3Picture;

#ifdef T3_BUILD
#define T3_EXPORT __declspec(dllexport)
#else
#define T3_EXPORT
#endif

T3_EXPORT int t3_api_version(void);
/* NULL and a short reason when the file does not hold two views this library can pair. */
T3_EXPORT T3Stereo *t3_open(const T3Open *request, T3Info *info, char *reason, int capacity);
T3_EXPORT int t3_stream(T3Stereo *s, int index, T3Stream *out);
/* stream -1: the container. Returns 0 while entry i exists. */
T3_EXPORT int t3_tag(T3Stereo *s, int stream, int i, const char **key, const char **value);
T3_EXPORT int t3_chapter(T3Stereo *s, int i, int64_t *start_us, int64_t *end_us, const char **title);
/* Reader side. The packet stays valid until the next read, seek or close. */
T3_EXPORT int t3_read(T3Stereo *s, T3Packet *out);
T3_EXPORT int t3_seek(T3Stereo *s, int stream, int64_t time, int backward);
/* Decoder side; may run on another thread than the reader. */
T3_EXPORT int t3_send(T3Stereo *s, const T3Packet *packet); /* NULL drains */
T3_EXPORT int t3_receive(T3Stereo *s, T3Picture *out);
T3_EXPORT void t3_release(void *handle);
T3_EXPORT void t3_flush(T3Stereo *s);
T3_EXPORT void t3_close(T3Stereo *s);
/* Titles of a disc image as JSON (the headset's list); returns its length or a failure. */
T3_EXPORT int t3_disc(const T3Open *request, char *json, int capacity);
T3_EXPORT const char *t3_build(void);

#ifdef __cplusplus
}
#endif
#endif
