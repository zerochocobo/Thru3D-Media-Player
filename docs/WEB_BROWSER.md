# Browser and web-video scope

## Current 0.17.6 site status

Featured Beta covers the recorded Quest paths for Niconico, TikTok, Instagram Reels, Internet Archive, TED Talks and Dailymotion. Each validated path starts in Featured, selects a video on the site, uses the real page button, checks native audio/video and seeking, then returns to the same paused page. For Dailymotion, the button appears after the main video starts. Coverage is limited to the tested paths and media on Quest. Foreign sites keep the manual playback button and supported in-page Beta controls. The foreign toolbar URL-only Beta route remains disabled.

Naver Clip has an international Featured entry. iQIYI, Youku, Twitch, Streamable, Odysee and Naver Clip remain unmarked pending the required site paths. The China-store catalog retains the original seven domestic sites regardless of UI language.

Quest 精选播放 Beta 的已验路径涵盖 Niconico、TikTok、Instagram Reels、Internet Archive、TED Talks 和 Dailymotion，范围限于实测选片、原生音画、定位及原页暂停返回。国际精选新增 Naver Clip 入口，国外手动播放保留，Beta 由受支持的网页内按钮启动。PICO 中国商店精选保持 7 个国内站点。

The standard channel includes a GeckoView browser (Beta), with up to four tabs and four visible windows on the higher-performance tier (two on the lower tier). Floating/cinema placement, draggable chrome, title/close/navigation controls, system/ray keyboard input and recovery share the player UI. Inactive sessions are unloaded/recovered to bound work. Normal exit coordinates profile shutdown; website state is not guaranteed after force termination. Bookmarks/history are separate from website login; clearing history does not sign out. Cookies, logins, profile directories, URLs and user libraries stay outside this Git source.

Eligible explicitly requested web video can hand off to native playback and return to its originating tab; fullscreen stays in the browser from0.17.1. The extractor/runtime uses pinned yt-dlp and youtubedl-android; page-derived media/projection and selected browser-session information are passed through bounded runtime interfaces. Signed links/cookies are runtime data, never shipped credentials. Only selected compatible formats are handed off; YouTube selection is bounded to up-to-4K SDR, not every representation or hardware format. Flat, VR180, 360° and EAC depend on actual stream metadata; a page label is not a projection guarantee. The optional captured spherical-metadata test fixtures are supplied separately; no video/audio sample payload is published.

Site adapters, login permissions, geoblocks, DRM, codecs, expiring links and network conditions can prevent handoff. Subscription pages staying in the website do not establish working premium playback or permission to extract it. Historical disabled/incomplete adapter states are described by dated sections; current availability follows the status above. No bypass of DRM/paywalls or universal website playback is claimed. Browser navigation and native media extraction remain distinct operations.

Featured sites use horizontal icon/name cards with catalog pagination. In 0.17.6 the six scoped overseas Featured journeys above and validated domestic branches have directory markers. Badges are not all-site guarantees, and merely appearing in the catalog is not playback acceptance. Changing language or distribution channel returns to the first page.

## Optional LAN management

The user explicitly starts temporary bookmark/history sharing for a phone/computer on the same network. It supports search/edit, bookmark import/export and copying/removing history, with an optional pairing code and confirmation before closing access. The random access token, pairing state and remote edits are runtime user data. Stop sharing when finished. The Git source includes the local HTML/JS/CSS and synthetic socket/frontend tests, not any real library, token, browser session or device log. No automatic upload is configured.

## Channel and preparation

Both `standard` and `pico_cn_store` enable the browser. The China channel shows only Chinese featured sites (Bilibili, Weibo, Tencent Video, Mango TV, Youku, iQIYI and Douyin), regardless of UI language; standard retains the full catalog. This filters curated recommendations rather than arbitrary address entry. Account web login stays independent. These are build-time channels, not saved preferences, and keep the same application ID/signing identity; installing one over the other replaces it rather than creating a second app. Source defaults to standard. No channel change clears website data or implies store approval.

The pinned GeckoView ARM64 artifact/source revision, MPL-2.0, yt-dlp/Android wrapper notices and ICU charset detection notice accompany `third_party`. Binaries, Python runtime, engine AAR and yt-dlp asset are external preparation inputs. Build-Player prepares/verifies the runtime and browser toolchain, checks packaged runtime/channel fields and retains runtime platform min/target SDK. Public verification does not log into a website or operate a headset. See [build instructions](BUILD.md) and [licensing](LICENSING.md).

浏览器为Beta，站点、DRM、网络与实际格式会限制播放。普通与国内渠道均开放入口，国内渠道精选仅显示中国网站；源码不含Cookie、书签历史、分享口令、登录档案或真实视频样本。

## 0.15.2 window and media detection behavior

Windows are peers with explicit close, merge and tab-transfer controls. New tabs offer paginated featured sites/bookmarks. Handoff state belongs to its source page; other windows stay available. Native handoffs do not add global playback history. Multiple visible windows do not promise concurrent native video playback.

Per-site media detection is opt-in. Eligible captured streams can retain the selected website quality, including compatible server direct-play/resume. A failed quality-preserving transfer returns to the browser instead of silently substituting a lower-quality preview. DRM/EME and unsupported containers stay in the website. Signed links, request headers and cookies are ephemeral session data, excluded from source. This release retains the pinned extractor/Python/QuickJS fallback; a future Gecko-only architecture is not implemented here.

The optional Meta store target uses `quest_store`, enables the full browser/catalog, and has the separate `com.thru3d.quest` application identity. Request it explicitly with Build-Player `-QuestStore`; it does not replace either PICO channel.

## Bilibili Play (Beta), 0.16.0

The separate Beta button preserves the original Play route. It reads the active logged-in browser session and current UGC part/PGC episode responses, binds declared full-file tracks to actually observed requests and retains origin-scoped headers. It pauses source-page playback before resolution. Stale/cross-episode responses, absent tracks, DRM, unavailable entitlement, unsupported formats or site changes can return the user to the browser; member access is not universally supported and permissions are not bypassed. No account import, cookie/profile export or live media URL is part of this repository. Python/QuickJS/yt-dlp remain prepared runtime dependencies.

0.16.1 adds region focus and provider-specific in-headset authentication windows, preserving sessions across ordinary panel visibility and guarding detached input teardown. Ordinary controls are gated behind authentication; cookies/tokens remain runtime-private. Bilibili Beta waits for current-media readiness and preserves primary capture through previews, cancellation and restored sessions. Retired Gecko sessions release media before native playback. No real-account universal login acceptance is implied.

In 0.16.2 Douyin native/Beta playback remains unavailable. Adapter and diagnostic source is retained for development; its presence is not a supported user route. No live site/account or DRM acceptance is established by source-only checks.

0.16.3 improves cloud authorization font visibility and restarts eligible desktop/mobile mode retries at the authorization entry with the chosen viewport already applied. Browser/account authorization windows share the managed Gecko profile, while provider nonce/state checks and tab delegate separation remain. This does not establish universal provider login acceptance. Douyin remains closed in the public export, including Debug research capture; adapters and synthetic tests remain technical source only.

0.16.5 supports independent edge/corner resizing across nominal viewport thresholds, portrait layouts and pixel-budget limits; beyond layout bounds the window scales rather than repeatedly changing page resolution. Current-page state is restored after eligible SPA native handoff. Trust follows the verified page/frame's real current-media requests and track identity, including related hosting domains; each request retains only its own observed credential scope. This does not authorize copying cookies/Authorization to unrelated requests.

In the historical 0.16.5 release Douyin was temporarily unavailable after the featured-entry regression, including diagnostic overrides; paused Douyin/Mango/Youku research is not resumed by this source synchronization. Historical direct-page results do not establish featured/home/unchanged-URL switching acceptance. Jellyfin/Plex web adapters are retained source and are not advertised as completed0.16.5 features; normal media-library support is separate.

## 0.17.0 scope

Experimental page/focused-region stereo conversion and person passthrough can be combined; controls sit below the page and are captured sharply. Adapted Bilibili/Weibo/Tencent/Mango sites prefer Beta and current-document handoff, supported HEVC/TS/inline metadata and retained-document return. Scope follows observed current-media association and protection checks, not all site content. Douyin remains unavailable; this source synchronization performs no live site probes or paused domestic-site research.

## 0.17.1 explicit handoff and pure-page view

Fullscreen and Emby/Jellyfin/Plex page playback stay in the browser; no automatic pause, native-player switch or speculative background pre-resolution is triggered by them. Users retain browser 3D and explicit playback actions. Existing server buttons/retained-document return remain; the proposed new server Beta experiment is withdrawn. Pure-page view hides chrome/resize handles while preserving page interaction/focus, with an explicit way back. The strength popup stays above the lower frame. Compatible Youku Beta uses actual current-media association and source-scoped requests; site/account/entitlement/verification limits remain. Passive iQIYI diagnostic source is not an enabled Beta or a completed release feature.

## 0.17.2 adapted routes and controls

iQIYI, Douyin and Niconico add site-specific Play Beta routes with actually observed current-media/request binding and retained-page return. Niconico reuses the observed signed master manifest and restores time through the bound player setCurrentTime API. Foreign sites keep the legacy manual button independently cancellable alongside Beta; domestic presentation is unchanged. This supersedes the older Douyin/iQIYI availability statements above, without claiming all-content, entitlement or headset acceptance. Server buttons remain the existing manual ones; no fullscreen auto-handoff or withdrawn server experiment is restored. Keyboard visibility, address-field paste and focus aspect matching improve; hidden controls can optionally enable browser3D. Unfocused-key delivery and per-site fullscreen chrome behavior are not advertised as verified features.

## 0.17.3 site and recovery scope

Twitch public clips, TikTok detail, TED and Dailymotion have bounded reported headset handoff/seek/retained-page checks. Instagram headset evidence covers explicitly silent content; its audible hardware branch is not accepted. Red Bull, Streamable, Internet Archive and Odysee add adapter/entry source with local checks, not complete headset acceptance. iQIYI active SDK-quality/full-timeline binding, escaped Youku IDs and source-reset recovery change, but remaining hardware/site challenges are not declared solved. New adapters keep observed current-media identity, protection and per-request credential scope; foreign legacy manual actions remain independently available. History shortcuts and rejected external-app navigation retain the page. Generic OpenXR system-keyboard fallback/selection improves. This synchronization performs no live-site research, APK build or headset operation and does not resume the paused website task.

0.17.5 adapts ordinary rendered-player ownership/SPA changes, large HLS/MP4 declarations and complete iQIYI bridge payloads. Naver Clip/Reddit retain separate limited page/device evidence, but have no accepted Featured-entry chain; their new source is not catalog acceptance. The TED manifest/script/test inputs match the recorded release cut; their inclusion is not headset acceptance or a new Featured badge. No observed cookies, tokens, signed media addresses or user profiles are exported. Synthetic large-wire fixtures use declared.test/sdk.test data, not captured account payloads.

## Ordinary video files and browser placement

On supported pages, the existing Open in built-in player button becomes available when the browser detects a compatible ordinary video file. Clicking it pauses playback in the original document and starts the native player. Returning leaves the original page paused until the user explicitly resumes it. The return action is tied to the original document, media element and source. A Quest test covered playing a compatible video, seeking, returning, resuming the page and opening it again. Compatibility varies with the site and media.

Short trigger taps tolerate more ray travel. Browser windows reopen in front of the viewer when saved positions fall outside the visible placement range. Featured Beta coverage is listed above.

## Browser focus in 0.17.10

Free rectangle selection reshapes the focused floating window around the selected page region. Focus video uses the active page's video geometry. In frameless mode, pointing at the window edge reveals its resize handles. Quest 3 checks covered both Bilibili Beta entries for selected 8K and 4K streams, including native seeking and paused return to the original document. Coverage is limited to the tested paths.

The free-region change includes a contribution by [@ghanshyamv1](https://github.com/ghanshyamv1). The page-structure video focus implementation was inspired by [PR #10](https://github.com/zerochocobo/Thru3D-Media-Player/pull/10).

## Bilibili playback in 0.17.11

Compatible live streams support Play Beta and quality switching in the built-in player. Compatible on-demand videos maintain the selected quality when handing off the current video. Quest 3 verification covered selected live and 8K and 4K on-demand paths. PICO playback validation remains pending.

## Playback Beta diagnostics in 0.17.12

Standard Release diagnostics include playback stage information. Bilibili Beta can report an unsupported format separately from a generic playback failure. PICO Neo3 verification covered a selected AVC handoff, with the tested 8K path still unresolved.

## Bookmark previews in 0.18.0

Bookmarks saved from an active page can show a locally stored thumbnail. The capture follows the focused region when one is active. Users can switch to a list view. Compatible Bilibili videos opened from lists or bookmarks can show Play Beta when the current video is ready.

## Codec and rendering fallback in 0.18.1

Android devices without a hardware AV1 decoder disable AV1 in browser playback and WebRTC codec selection. OpenXR runtimes without Android-surface swapchains can use the eye-buffer browser path.

## 0.18.7 browser picture controls and danmaku

Picture Quality Mode is off by default and applies sharpening/denoising immediately to the focused region or whole page. As of 0.18.8, browser sharpening and denoising settings are independent of the player's per-video settings; browser super resolution is currently hidden. Bilibili on-demand Playback Beta offers optional VR danmaku with surround/rain modes, transparency and screen-occlusion controls (inspired by @Ao_Lei). It is off by default and is not enabled for arbitrary sites. Failed page loads show a reason and Retry. Device performance and visual acceptance require separate validation.

## 0.18.9 display fixes

Webpage 2D-to-3D retains stereo output while a new page frame and depth upload are coordinated. The Douyin webpage purple-video fix restores the original video display in the affected WebGL page path; the release record names Quest 3 verification and does not establish all-device or all-format acceptance. Flat frame edges is an optional video/page control, off by default.

## 0.18.10 browser and external playback

Douyin uses the original video audio path to avoid affected page loudness processing. The pinned YouTube extractor is updated; signed-in extraction still needs headset verification. OpenXR account web login retains the app keyboard when focus changes. Explicit failure logs may include a sanitized public page address/media IDs; public-source remote upload remains disabled and local export/Wi-Fi sharing remain available. Android app shares can open a single compatible video, with range-reading compatibility for affected NAS sources.

## 0.18.11 URL-based handoff

Pause web video while resolving is off by default. With it enabled, the URL-based route pauses first and starts native playback at that position. Reloading the same video element no longer causes a false video-changed error on that route. Strict capture/source checks for captured-stream handoff remain. Current Quest 3 validation does not establish ad-account, Quest 2 or PICO acceptance.

## 0.19.5 curvature, downloads and selection

Web settings offer a shared horizontal Screen curve angle from 0 to 180 degrees. Cylinder-capable composition layers bend the page; unsupported runtimes stay flat, the header stays flat, focused-region drawing temporarily flattens the page, and the cinema far screen is unchanged. Open web settings from the browser home page beside History and Bookmarks.

The download list shows progress, cancellation and opening compatible files under Download/Thru3D. Selection mode selects/copies text, saves compatible media, and opens/copies links; Blob streams cannot be saved. Prompts and menus use dialogs over the page. Eligible spatial web video handoff retains its projection/stereo layout; canceling is not reported as failure, and compatible recent web videos can be resolved again. Downloads, cookies, credentials, saved selections and private browsing data are runtime user data and are excluded from public source.

## 0.19.6 web handoff

Featured Sites adds Migu Video, with Play (Beta) for compatible on-demand material and public sports highlights, and broader eligible iQIYI long-form/feed support. Current-video ownership checks prevent incompatible candidates and unexpected episode switches on return; long iQIYI metadata can use the bounded transport path. CCTV capture adapters in the source are not a declaration of featured-site acceptance. Protected content and incompatible formats remain in the page.

## 0.19.7 saved logins and toolbars

Browser logins can be saved encrypted and autofilled. Wide windows use two toolbar rows, and cinema toolbar placement is remembered when re-entering after turning the head. Saved credentials and private browsing records are not part of the source distribution. CCTV Featured Sites and eligible Play (Beta) flows, Migu sports highlights, iQIYI short videos and selected silent MP4s retain document/source ownership and format gates. Local fixtures do not certify arbitrary website videos or accounts.

## 0.19.10 streaming

Eligible YouTube sources can open in the native player up to 4K. Compatible HDR sources are accepted with SDR preferred at equal resolution/frame rate; this is not a claim of native HDR headset output. The FFmpeg patch preserves VP9 container PQ/HLG markings where a decoder reports SDR, and passes source frame rate to MediaCodec for system policy. PICO enhancement still depends on the device/system decision. Larger HLS segments are accepted; playlists referring to the sender’s loopback are interpreted using their original playlist host. Unreachable sender segments report guidance rather than a general codec claim.

## 0.19.11 bare-hand lock

After hiding the floating browser menu, use the toolbar hand-lock button: hold a bare-hand pinch for one second or click with a controller. Raise a hand to show the unlock marker. Controllers remain usable, including reopening the browser frame without unlocking hands. Video and browser locks are independent; closing the browser clears its lock. This button is not provided on the cinema's distant browser screen, which has no hide-menu control.

## 0.19.12 addresses and media-server playback

Address input normalizes full-width punctuation and uses HTTP for eligible local-network addresses without a scheme; malformed addresses produce an error without leaving a hidden browser holding menu input. Emby/Jellyfin web playback can load external ASS/SRT and other supported text subtitles when switching to the native player, with Jellyfin handoff corrected. CPU/GPU depth selection and first-use preparation messages share the video setting; source tests do not establish live-site/account acceptance.

## 0.19.13 floating windows and eye pointing

Web settings provide a per-window Window size slider, applying in real time with a 6.75 m maximum (previously 4.5 m). CPU/GPU portrait matting shares the video preference.

On the supported Space Pro eye-pointing path, focused pages hide the gaze dot while leaving interaction active; holding a pinch shows it, and looking toward the toolbar reveals it. Free-region focus uses look at one corner + pinch, then look at the other corner + release. Mouse/head-pointing behavior is separate. In 0.19.13 the Eye pointing (beta) control was temporary and restored at launch or after an unconfirmed 20-second interval. In 0.19.14 it has its own On/Off row under Gestures and remembers a confirmed choice; see below. Fallback uses application joint rays and runtime click input; Space Pro usability of that fallback still requires headset testing.

## 0.19.14 eye pointing and featured sites

Eye pointing is an On/Off row above the operating-hand choice in the Gestures page. Selecting Off starts a 20-second confirmation interval; a successful hand/controller menu selection confirms and saves it (the Off control reads Confirm off with the countdown). Selecting On saves immediately. An unconfirmed timeout restores eye pointing without saving; a previously confirmed Off starts directly with gestures next time. The release wording highlights the Confirm off button, while any successful menu selection satisfies recovery confirmation.

Featured sites add Hongguo Short Drama and Tencent Sports with the existing Play (Beta) boundary: only compatible on-demand/live sources, entitlement/account/site restrictions apply. Supported on-demand handoff seeks and returns its position to the page. Shared CPU/GPU depth defaults and depth interpolation apply to web pages; actual site/headset acceptance is separate from local fixture checks.

## 0.19.15 big-screen return and settings

Open pages on the big screen is a default-off preference visible in cinema/beach scenes. When enabled, newly opened pages use the scene screen and pause the prior movie. Independently of that preference, a page that handed off from the big screen returns there after Play (Beta); a leftover movie URL no longer forces a floating window. Quest 3 cinema handoff/return was tested; beach and multi-window headset behavior lack the same verification.

Web settings open on General and provide a separate 2D-to-3D tab in a narrower panel. Eye-dot preference does not remove the pointer from ordinary web content: focused regions retain the existing hide-dot behavior, and controls outside the page follow the disabled-dot preference. These are separate from menu button assistance.

## 0.19.16 windows and playback

A window can keep up to four tabs active on higher-performance headsets when memory allows. Bilibili can reuse content pages. Youku desktop playback at higher quality depends on an existing Widevine certificate on the headset. Floating windows retain a move handle when the toolbar is hidden and gestures are unlocked. The gaze dot remains visible on cloud sign-in pages and on picture-in-picture and AirPlay controls.

## 0.19.18 cinema and beach controls

On the Cinema and Beach big screens, the browser toolbar hides after three seconds of inactivity. Full-screen and video focus modes hide it immediately. Point at the lower edge of the screen to bring back the bottom bar. During web playback, ambient audio in Beach, Wizard’s Attic and ambience themes fades out. It returns when playback pauses or ends.

## Window orientation

Floating browser windows remember a separate size and zoom for portrait and landscape. Assign controller combinations to switch orientation or rotate the page by 90° in either direction. In cinema and beach scenes, resize projected pages and PC streams by dragging a corner or holding the grip and moving the stick.

## Private windows and extensions

On standalone headsets, use the mask button on the browser home page or the tabs panel to open a private window. Private windows share a temporary session. Closing the last one clears its cookies and sign-ins. Private browsing does not add history entries. Files you download remain on the device. To clear saved sessions in ordinary windows, open Website Data and remove one site or all sites.

Use the puzzle button to install and manage Firefox extensions. Check the permissions before installation. Extensions you install do not run in private windows. Some desktop extensions may be incompatible. The Windows player uses WebView2 and supports private windows and site data controls separately.

On Windows, open Extensions to install a compatible Microsoft Edge extension from the store or a local folder. Inspect the requested permissions first. You can disable or remove an extension and open its settings or popup. The player checks for store updates daily and asks before granting additional permissions.

## WebXR on Quest

In the built-in browser, enable **VR websites** under General in browser settings, restart Thru3D and open a site that offers a VR session. Approve the site on first use. Press the left controller’s menu button to leave the session. The option is off by default.

The integration connects GeckoView to the headset through `WebVrNative.kt`, `native/xr-layer/web_vr.cpp` and `app/godot/scripts/web_vr.gd`. When updating GeckoView, check that `third_party/geckoview/moz_external_vr.h` matches the external VR interface for that build.
