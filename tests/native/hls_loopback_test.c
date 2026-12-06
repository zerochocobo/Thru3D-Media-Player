/* gcc -std=c11 -Wall -Wextra -Werror tests/native/hls_loopback_test.c -o hls_loopback_test && ./hls_loopback_test */
#include "../../native/mpv/hls_loopback.h"
#include <assert.h>
#include <stdio.h>

static int checks;

static void rebased(const char *playlist, const char *ref, const char *expected)
{
    char *out = quest_hls_loopback_rebase(playlist, ref);
    if (!expected) {
        if (out) fprintf(stderr, "unexpected rebase of %s -> %s\n", ref, out);
        assert(!out);
        assert(!quest_hls_loopback_reference(playlist, ref));
    } else {
        if (!out || strcmp(out, expected)) fprintf(stderr, "%s -> %s, want %s\n", ref, out ? out : "(none)", expected);
        assert(out && !strcmp(out, expected));
        assert(quest_hls_loopback_reference(playlist, ref));
    }
    free(out);
    checks++;
}

int main(void)
{
    const char *lan = "http://192.168.2.4:9978/proxy?do=m3u8&id=1";
    /* CFY77JG9: same port and path on the sender. */
    rebased(lan, "http://127.0.0.1:9978/proxy?do=ts&n=0", "http://192.168.2.4:9978/proxy?do=ts&n=0");
    rebased(lan, "http://127.0.0.1/seg.ts", "http://192.168.2.4/seg.ts");
    rebased(lan, "http://127.9.8.7:81", "http://192.168.2.4:81");
    rebased(lan, "https://localhost:9978/k?x", "https://192.168.2.4:9978/k?x");
    rebased(lan, "http://LocalHost.:1/a", "http://192.168.2.4:1/a");
    rebased(lan, "http://player.localhost:1/a", "http://192.168.2.4:1/a");
    rebased(lan, "http://0.0.0.0:9978/a", "http://192.168.2.4:9978/a");
    rebased(lan, "http://[::1]:9978/a", "http://192.168.2.4:9978/a");
    rebased(lan, "http://[::ffff:127.0.0.1]:9978/a", "http://192.168.2.4:9978/a");
    rebased(lan, "crypto+http://127.0.0.1:9978/a", "crypto+http://192.168.2.4:9978/a");
    rebased("https://nas.example:8443/live/index.m3u8", "http://127.0.0.1:9978/a", "http://nas.example:9978/a");
    rebased("http://[fd00::4]:9978/p", "http://127.0.0.1:9978/a", "http://[fd00::4]:9978/a");

    /* This app's own playlists on loopback, and references to other hosts, stay. */
    rebased("http://127.0.0.1:41234/0123abcd/playlist.m3u8", "http://127.0.0.1:41234/0123abcd/seg.ts", NULL);
    rebased("http://localhost:9978/proxy", "http://127.0.0.1:9978/proxy", NULL);
    rebased("http://[::1]:9/p", "http://127.0.0.1:9/a", NULL);
    rebased(lan, "http://192.168.2.4:9978/proxy?n=1", NULL);
    rebased(lan, "https://cdn.example/seg.ts", NULL);
    rebased(lan, "http://128.0.0.1/seg.ts", NULL);
    rebased(lan, "http://127.0.0.1.example/seg.ts", NULL);
    rebased(lan, "http://localhost.evil.example/seg.ts", NULL);
    rebased(lan, "http://127.0.0.256/seg.ts", NULL);
    rebased(lan, "http://127.1/seg.ts", NULL);            /* not a dotted quad: left to the resolver */
    rebased(lan, "http://user@127.0.0.1/seg.ts", NULL);  /* credentials: not ours to move */
    rebased("http://user:pw@192.168.2.4:9978/p", "http://127.0.0.1:9978/a", NULL);
    rebased(lan, "seg.ts", NULL);
    rebased(lan, "file:///sdcard/a.ts", NULL);
    rebased(lan, "rtmp://127.0.0.1/a", NULL);
    rebased("file:///sdcard/index.m3u8", "http://127.0.0.1:9978/a", NULL);
    rebased(lan, "http://[::2]:9978/a", NULL);
    rebased(lan, "http://[]:9978/a", NULL);
    rebased(lan, "http:///a", NULL);
    rebased(NULL, "http://127.0.0.1/a", NULL);
    rebased(lan, NULL, NULL);
    printf("HLS loopback checks passed: %d\n", checks);
    return 0;
}
