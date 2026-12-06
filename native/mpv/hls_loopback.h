/*
 * Thru3D: playlist references to the sending device's own loopback address.
 *
 * A TVBox-style app on a phone serves its HLS playlist at http://127.0.0.1:9978/proxy and
 * lists the segments at that same address. Casting it rewrites only the outer address to
 * the phone's LAN address, so the headset fetches the playlist from the phone and then
 * tries every segment on its own loopback, where nothing answers (CFY77JG9).
 *
 * From this device, a loopback reference inside a playlist fetched from another host can
 * only fail, or reach a service of this device that the sender has no business reaching.
 * It is read as the playlist host's own address: the host is replaced, the scheme, port,
 * path and query are kept. Playlists this app serves on loopback itself are never touched,
 * because their own host is loopback.
 *
 * Plain C with no MPV dependencies; tests/native/hls_loopback_test.c checks it, and the
 * MPV patch 0011 carries this same file as demux/quest_hls_loopback.h.
 */
#ifndef QUEST_HLS_LOOPBACK_H
#define QUEST_HLS_LOOPBACK_H

#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

struct quest_url_host {
    const char *host;      /* without brackets */
    size_t host_len;
    const char *after;     /* ":port/path?query", "/path", or "" */
    bool bracketed;
};

static inline bool quest_ascii_ieq(const char *a, size_t len, const char *b)
{
    if (strlen(b) != len)
        return false;
    for (size_t i = 0; i < len; i++) {
        char x = a[i], y = b[i];
        if (x >= 'A' && x <= 'Z') x = (char)(x - 'A' + 'a');
        if (x != y)
            return false;
    }
    return true;
}

/* Length of "http://" or "https://" at the start, or 0. */
static inline size_t quest_http_scheme(const char *url)
{
    if (strncmp(url, "http://", 7) == 0 || strncmp(url, "HTTP://", 7) == 0)
        return 7;
    if (strncmp(url, "https://", 8) == 0 || strncmp(url, "HTTPS://", 8) == 0)
        return 8;
    return 0;
}

static inline bool quest_split_host(const char *url, struct quest_url_host *out)
{
    size_t scheme = quest_http_scheme(url);
    if (!scheme)
        return false;
    const char *start = url + scheme;
    size_t authority = strcspn(start, "/?#");
    if (authority == 0 || memchr(start, '@', authority))
        return false; /* no host, or credentials: leave it alone */
    if (start[0] == '[') {
        const char *close = (const char *)memchr(start, ']', authority);
        if (!close || close == start + 1)
            return false;
        out->host = start + 1;
        out->host_len = (size_t)(close - start - 1);
        out->after = close + 1;
        out->bracketed = true;
        if (out->after != start + authority && out->after[0] != ':')
            return false;
    } else {
        const char *colon = (const char *)memchr(start, ':', authority);
        out->host = start;
        out->host_len = colon ? (size_t)(colon - start) : authority;
        out->after = start + out->host_len;
        out->bracketed = false;
        if (out->host_len == 0)
            return false;
    }
    return true;
}

/* Dotted IPv4 with four decimal parts, first part 127; or 0.0.0.0. */
static inline bool quest_ipv4_loopback(const char *host, size_t len)
{
    unsigned parts[4];
    int count = 0;
    size_t i = 0;
    while (count < 4) {
        size_t digits = 0;
        unsigned value = 0;
        while (i < len && host[i] >= '0' && host[i] <= '9' && digits < 3) {
            value = value * 10 + (unsigned)(host[i] - '0');
            i++;
            digits++;
        }
        if (digits == 0 || value > 255)
            return false;
        parts[count++] = value;
        if (count < 4) {
            if (i >= len || host[i] != '.')
                return false;
            i++;
        }
    }
    if (i != len)
        return false;
    return parts[0] == 127 || (parts[0] == 0 && parts[1] == 0 && parts[2] == 0 && parts[3] == 0);
}

static inline bool quest_host_loopback(const struct quest_url_host *h)
{
    const char *host = h->host;
    size_t len = h->host_len;
    if (h->bracketed) {
        if (quest_ascii_ieq(host, len, "::1") || quest_ascii_ieq(host, len, "::"))
            return true;
        if (len > 7 && quest_ascii_ieq(host, 7, "::ffff:"))
            return quest_ipv4_loopback(host + 7, len - 7);
        return false;
    }
    if (len > 0 && host[len - 1] == '.')
        len--;
    if (quest_ascii_ieq(host, len, "localhost"))
        return true;
    if (len > 10 && quest_ascii_ieq(host + len - 10, 10, ".localhost"))
        return true;
    return quest_ipv4_loopback(host, len);
}

/* True when ref is an http(s) loopback reference inside a playlist from a non-loopback http(s) host. */
static inline bool quest_hls_loopback_reference(const char *playlist, const char *ref)
{
    struct quest_url_host top, nested;
    if (!playlist || !ref)
        return false;
    if (strncmp(ref, "crypto+", 7) == 0 || strncmp(ref, "crypto:", 7) == 0)
        ref += 7;
    if (!quest_split_host(playlist, &top) || !quest_split_host(ref, &nested))
        return false;
    return quest_host_loopback(&nested) && !quest_host_loopback(&top);
}

/* The rebased reference (caller frees), or NULL when ref stays as it is. */
static inline char *quest_hls_loopback_rebase(const char *playlist, const char *ref)
{
    if (!quest_hls_loopback_reference(playlist, ref))
        return NULL;
    size_t prefix = (strncmp(ref, "crypto+", 7) == 0 || strncmp(ref, "crypto:", 7) == 0) ? 7 : 0;
    struct quest_url_host top, nested;
    quest_split_host(playlist, &top);
    quest_split_host(ref + prefix, &nested);
    size_t head = (size_t)(nested.host - ref) - (nested.bracketed ? 1 : 0); /* prefix + scheme */
    size_t tail = strlen(nested.after);
    size_t size = head + top.host_len + (top.bracketed ? 2 : 0) + tail + 1;
    char *out = (char *)malloc(size);
    if (!out)
        return NULL;
    char *p = out;
    memcpy(p, ref, head); p += head;
    if (top.bracketed) *p++ = '[';
    memcpy(p, top.host, top.host_len); p += top.host_len;
    if (top.bracketed) *p++ = ']';
    memcpy(p, nested.after, tail + 1);
    return out;
}

#endif
