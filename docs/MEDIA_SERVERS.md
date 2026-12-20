# Media servers

## Library updates and folder order

Use the scan control at the top right of either view to refresh a library and follow its progress. Covers update without opening the media. The local library also checks for file changes in the background, preserving favorites, file edits and the home page scroll position. If you open an internal-storage file that has been deleted, the player shows a message and removes that entry.

On fnOS, folders open in title order by default. Once a folder has loaded completely, natural sorting places names such as Episode 2 before Episode 10.

Select HTTP or HTTPS, enter a hostname or IP address, and check the port. A blank port uses 80 for HTTP or 443 for HTTPS. You can also paste a full URL. Emby, Jellyfin and fnOS accept an optional client name. Follow the server operator’s rules. If the server returns a brief reason with an HTTP 403 response during sign-in, the form can display it.

0.19.3 adds FN Media (飞牛影视 / fnOS) to the media-server account and discovery paths. Discover a server on the local network or enter its address manually, sign in, browse poster pages, movies and series/seasons, and open compatible original videos. New fnOS entries prefill port 8005 for HTTP. Explicit ports, paths and HTTPS addresses are preserved. Server identity is checked before login, requests use the server's authorization header, season paging uses lookahead when the server reports only the current page size, and artwork adapts to its image routes. This is native media-library support, separate from embedded-browser web adapters.

Account passwords, tokens, saved profiles, LAN captures, test sessions and private relay setup are not distributed. Tests use local fixtures and illustrative addresses. Standalone tools/media/fnos-lan relay files remain private and are neither APK inputs nor public build dependencies. The icon is an identifying product mark; its original artwork and attribution are retained in [provider sources](../third_party/provider-icons/SOURCES.md) and [packaged credits](../third_party/player-licenses/provider-icons.txt).

On composition-layer-capable devices, compatible AirPlay/DLNA 2D casting can avoid an extra image rescale. Fallback paths remain available. This source change does not establish every headset/format or real-phone casting acceptance. PDFs on player-managed USB drives/card readers use the managed descriptor path for both page browsing and the book reader; device permissions and media compatibility still apply.

## 0.19.6 chapters and seek previews

Emby and Jellyfin expose chapter thumbnails, seek-bar markers, a chapter list and the current chapter name. Compatible Emby BIF and Jellyfin Trickplay supply time-based preview images while pointing at the seek bar; chapter images are the fallback. Server support, authorization and available image metadata determine what can be shown. Account addresses accept a host or a compatible web-app address and connection diagnostics give more specific reasons.

Thanks to [@tanlidoushen](https://github.com/tanlidoushen) for the ideas and samples behind media-server animated covers, chapter thumbnails and seek previews: [sample project](https://github.com/tanlidoushen/thru3d-animated-samples). Sample media, server credentials, preview caches and private user libraries are not distributed in this source release.

## 0.19.7 PikPak and server browsing

PikPak (Beta) signs in through the official page inside Gecko, intercepts the registered loopback callback and exchanges a PKCE code in the encrypted cloud core. The registered client ID is public configuration, not a client secret; there is no relay server or embedded client secret. Tokens, saved accounts, passwords and authorization captures are private runtime data. The feature also appears in PICO China store builds. Free-account third-party transfer allowance was observed at about 5 GB/day; provider limits can change. Product-mark sources and notices are retained.

Emby/Jellyfin home pages add draggable featured banners and Latest rows; details scroll as a page, rows reuse their controls and covers decode in the background. The released Quest 3 observation was 65–73 fps while scrolling a 6,644-video Emby library, not a guarantee for every server/headset. Compatible animated chapter art and seek previews retain the [idea/sample contribution from @tanlidoushen](https://github.com/tanlidoushen/thru3d-animated-samples).

## 0.19.8 local library

Local files exposes a separate Local media library entry after Try Thru3D, without changing USB/folder browsing. With permission it selects existing common internal folders initially; external storage is selected explicitly. Grid view covers video, photos, music, books and models. Server view has video metadata/NFO, photo albums by folder, music albums by folder and books; it does not create an independent model library, read artist tags or scrape online metadata. TXT is excluded and the index is limited to 20,000 entries. Compatible sidecar BIF/Trickplay previews are reused.

Covers are produced one at a time at low priority, rest between jobs and pause during player/web-video/AirPlay playback. Folder settings show progress and persistent stop/resume. Removing a folder or clearing the index preserves original files; confirmed file deletion deletes originals. Saved indexes, private media and thumbnails are not source assets. Lists show only already-known dimensions/frame rates; old thumbnails are not retroactively probed. Info pages show grouped validated fields, precise frame rates and an EXIF location-presence indicator without coordinates. fnOS gains featured/latest rows, and compatible animated covers/chapter thumbnails are limited to four simultaneous players.

## 0.19.10 animation slots

An animated detail background has its own slot, so it can run alongside up to four compatible animated cards. The original media-animation/preview ideas and samples remain credited to [@tanlidoushen’s sample project](https://github.com/tanlidoushen/thru3d-animated-samples); no sample media is copied into public source.

## 0.19.11 reading and redirects

Baidu Netdisk long reads use up to three connections (the current interval plus two look-ahead intervals), validate byte ranges and retry only missing bytes. A rejected multipart request completes through one connection and keeps that file on the single-connection path. Local HTTP-fixture tests do not establish real-account throughput or bypass service limits. Redirect compatibility also improves for Emby, Jellyfin and fnOS Media; Emby STRM URLs may contain spaces or brackets. SMB reads avoid configured Wi-Fi HTTP proxies and distinguish denied access; MiniDLNA small-video and preview handling is corrected.

## 0.19.12 remote sources

If a direct remote-media URL fails, Emby, Jellyfin or fnOS can provide a server-mediated read path. 115 filename representation mismatches are handled with more specific playback failures. These compatibility fixes do not bypass authentication, authorization or provider limits.

## 0.19.13 account input and response types

Where a system keyboard exists, media-server and username/password cloud forms offer a System keyboard button beside the built-in keyboard. Switching applies to all fields in that form, including masked passwords, and resets on reopening; QIYU has no system keyboard entry. Full-width colons in server addresses are normalized. Account values, tokens and keyboard history remain user data and are excluded from this repository.

Shared first-read response checks reject HTML/JSON rather than all text/* types, allowing media mislabeled as text to reach normal probing. Rejected content types are included in failure details. This is a compatibility change, not an authentication bypass or confirmation against a real fnOS server.

## 0.19.14 network information and recovery

Network media Info shows Mbps before byte-rate units, read/peak speed, buffering and available Wi-Fi receive-link details. Test internet speed pauses playback and holds pre-reading; Simplified Chinese and PICO China store use speedtest.cn, other languages use speedtest.net. It opens a browser page, not an automatic diagnosis or throughput guarantee. Headset Wi-Fi reporting and completing those sites remain device/site dependent.

Diagnostics distinguish per-file upstream source counters for playback leases from proxy-byte counters on other paths; response/body stalls and zero-speed intervals contribute to averages, peaks use a ten-second window, and missing readings do not invent a speed. Upload preparation flushes existing samples, while public-source remote upload remains disabled. Network records exclude titles, URLs and network names; this scope does not describe all diagnostic sections.

Remote-read timeout and eligible disc-preflight failures retry once. Connection reset/refusal before playback invalidates the cached download URL so the next attempt obtains a fresh one. GuangYaPan renewal retains a per-mount device identity and shared rate limiting; original-file access remains, without new transcode-bitrate selection. Same-named cloud items remain visible, with ambiguous opens asking for rename. Provider diagnostics retain numeric error codes for 115/Quark, not access credentials. Local opening is not blocked by external certificate-cache failure; storage exhaustion has its own error and diagnostics.

## 0.19.15 Blu-ray folders and remote reads

A BDMV folder exposes a disc entry named after its parent movie folder, while the BDMV directory remains browsable. Selected Blu-ray metadata/streams are assembled into an in-memory virtual image for the existing disc path, including multi-directory/multi-extent files and paired stereo interleaving. Complete SSIF can supply paired streams when M2TS files are empty. Missing required data reports an incomplete Blu-ray; the local media-library index still does not collect BDMV folders. No sample disc, decoded frame, disc key or private fixture is included.

Quest 3 unattended validation covered local/SMB 3D folders, with earlier local/SMB/WebDAV validation for the initial path. First opening can spend time pre-reading many small metadata files. USB/SAF and every cloud provider are not equivalently verified; 115 folder opening timed out under its request limits. Do not infer universal directory/3D/DRM compatibility. The native MVC path improves a specific cross-layer SSIF mapping case using matching already-readable data; it does not add decryption. Unpairable stereo titles fall back to the 2D base view, and the title list may still label them 3D.

When first probing a remote media URL produces no HTTP status or returns 502, 503 or 504, Emby/Jellyfin/FN Media can keep the whole session on server-mediated reads. Explicit HTTP errors such as 403/404 do not trigger that rule, and server uplink can become the limit. DLNA can substitute the server host when a different advertised media/thumbnail host is unreachable. Thunder renewal requiring verification is reported as sign-in-required. Diagnostic additions use bounded reason categories/provider codes, not private captures or credentials.

## 0.19.16 photo casting and recovery

DLNA photos open in photo mode without adding a recent video or a cached thumbnail. The same sender can replace the picture or stop the session. A previously displayed video can reopen once after a switch or seek leaves it without a picture for 12 seconds. Waiting for network data or model preparation can delay recovery.

## Komga bookshelf

Find your Komga server on the local network or enter its address and sign in. Browse series and reading lists, open comics, PDFs or EPUBs, and resume reading with progress synced to your Komga account. Choose comic or book mode. The per-server option to skip book details opens the reader directly.

## Network settings

Open **Settings → Network** for connection status and a speed test. Browsing and playback have separate settings for HTTP proxies without authentication. Local network bypass and direct connections by hostname, IP address or CIDR are available. Restart the app after changing these settings. Cloud drive downloads use independent connections. Browser sign-in does not determine how a drive connects for file transfers.

For Emby, Jellyfin and fnOS Media, the player can ask the server to relay a remote source when it fails to respond or returns HTTP 502, 503 or 504. Playback rules apply to the headset’s connection to the media server. The server controls its own connection to the remote source.

## Search and favorites

Emby, Jellyfin and fnOS search across the current server even when you start from a single library. Search results and favorites can include series and collections. Open a series to browse its seasons without filtering them by the original search. Returning takes you back to the library where you started. When the server omits a reliable total, the player can continue loading pages beyond the first batch.
