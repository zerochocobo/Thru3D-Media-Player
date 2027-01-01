# Live subtitles

Automatic start is off by default. Choose **If no subtitles** or **Always** to start live captions automatically. Turning them off stops the current session and saves the choice for that video. The default view shows translated lines, using the original when a translation is unavailable.

Microsoft needs no API key. Test an OpenAI-compatible service before activating it, including configurations saved in older versions. When live captions start automatically with a custom provider, translation uses only the selected model. The full-video queue has a separate fallback policy.

For eligible videos, including those with existing subtitle tracks or external subtitle files, enable Live subtitles and choose the original language explicitly. Select English, Japanese, Mandarin, German, Spanish or Arabic to download the corresponding Moonshine pack. Existing private Mandarin files are reused after verification. German, Spanish and Arabic are available for on-demand playback and whole-film jobs. Media casts retain the original three Moonshine languages. AirPlay screen mirroring uses TinyASR, with a separate download for each of English, Japanese and Mandarin. SenseVoice is a separate optional model for Japanese, Mandarin, English, Korean and Cantonese. The player saves the model and its input language globally and keeps their subtitles separate. Existing subtitle style/line controls support original and optional translated text. No microphone capture or synthesized interpretation is added.

Video keeps playing while recognition prepares an 8/12/20-second lead. Seeking restarts work at the target and keeps the loaded model; progress and source errors are exposed. Some cloud sources and seeks still have long first-cue delays. Recognition completeness, accuracy, latency and minimum-device throughput are not guaranteed.

Original cues are reused within a bounded per-video cache. Persistence follows the independent per-file settings privacy policy; network content is not written when that policy allows local content only. Disabling persistence does not automatically erase previously saved data; use the existing per-file clearing action. Original and translated cues can share the same versioned cache; transport sessions remain runtime data.

## Subtitle translation in Toolbox

Choose videos from local storage, SMB or a cloud drive, select a recognition model and start the queue. You can use a separate translation model for full videos. Translating again keeps the recognized source text. To save SRT files beside a video, enable file management. Remote exports require a private folder. A task can update its own translation on local storage or supported SMB shares. Cloud name collisions produce timestamped copies.

Recognition runs on the headset. Online translation sends subtitle text and language choices to Microsoft or to your configured OpenAI-compatible service. The latter can receive nearby lines for context. For a partially usable full-film response the player keeps the translated lines and retries missing lines individually. Unresolved full-video requests can fall back to Microsoft, even when the primary model runs locally. Choose no translation for transcription only. Comic translation continues to use [Microsoft services](COMIC_READING.md).

Open Translation Service to set up a provider. For Ollama or a custom endpoint, choose HTTP or HTTPS and enter the host and port. You can request the model list before testing. Each service keeps its own settings and key after a successful test. Switch saved services from the live subtitle panel. Full-film tasks can use a separate reasoning model and wait longer for a reply. A slow local model may still trigger Microsoft fallback during live translation.

Enter your own key on the headset, import a local configuration or use the temporary HTTP form on a trusted LAN. The form closes after submission or 20 minutes. Delete an imported configuration file after setup. Android stores the key encrypted using Android Keystore. The translation history can keep source and translated text in memory for up to 50 batches. For format failures, the history view can also show the reason and the model reply. Clearing saved text or turning off retention clears these reply excerpts too. Statistics and saved subtitle files are separate.

在「工具箱 → 字幕翻译」中批选影片。语音识别在头显上运行。联网翻译会向微软或配置的兼容服务发送字幕文本和语言选择，大模型还可收到相邻字幕作为上下文。即使首选本地模型，请求失败时也会回退至微软翻译。只需转写时可选「不翻译」。手机填写使用临时 HTTP 页面，请在可信局域网内使用。导入配置后请删除含密钥的文件。记录页可关闭文字保留或清除内存中的原文和译文，统计与已保存的字幕文件单独管理。

## Separate runtime and models

`third_party/moonshine/model.json` pins the upstream source and model inputs. `app/godot/i18n/listening_packs.json` pins the downloads and their contents. Activate the Android toolchain before running `tools/environment/Prepare-Listening.ps1`. The normal build prepares the runtime. The optional `-Models` switch prepares English and Japanese inputs for pack generation. See [model hosting](MODELS.md#hosting-optional-model-downloads).

`native/tinyasr` holds the TinyASR source used for screen mirroring, with its changes noted at the top of each changed file. `tools/environment/prepare_live_captions.py` builds it for Android with Rust 1.91.0. `app/godot/i18n/live_caption_packs.json` pins its model downloads.

The retained upstream LICENSE expressly covers these streaming speech models under MIT; the same file separately describes non-streaming legacy models and TTS data with other terms. Do not infer those other models have the same grant. This Git source includes metadata, header, license and preparation tools, without model payloads, native binaries, private transcripts, recordings, credentials or device captures. The existing narration/reference-recording provenance limitation remains; see [models](MODELS.md).

实时字幕也可用于已有字幕的视频。Moonshine 的英语、日语、普通话、德语、西班牙语和阿拉伯语模型可按需下载。SenseVoice 支持普通话、粤语、日语、英语和韩语。AirPlay 屏幕镜像使用 TinyASR，英语、日语、普通话模型另行下载。识别在本机进行，翻译可选联网。逐片原文缓存遵循配置隐私策略；首次准备和跳转后可能等待较久。源码仓库不含模型权重、个人字幕／录音、设备数据或凭据。

## Full-film subtitle tasks (0.14.1)

The global task panel queues original or optionally translated full-film subtitles, with pause/resume, move-to-front, retry, cancel and completed-task cleanup. One recognition worker coordinates with active playback, live recognition, network buffering, protected-favorite locks and resource limits. Playback-priority and idle-only policies can leave work waiting; a queued task is not a completion guarantee. Recognized and translated cues are shared with live playback, with explicit prepared-task status and retry feedback. Current on-screen failed translations are retried automatically.

Durable eligible jobs/caches follow the independent per-file settings policy (all/local/none). Session-only entries are not made durable later; account changes pause affected network work. Privacy locking and the existing clearing actions apply. Queue/cache files, original/translated transcripts and account locators are app-private user data, excluded from this Git repository. Optional translation still sends recognized text to the same online providers; no offline translation or universal speed claim is made.

全片任务支持原文／双语、暂停继续、优先处理与重试，前台播放和隐私锁定可使任务等待。缓存与任务持久化遵循逐片配置策略；个人字幕、队列和账号位置均不公开。

## Dual text tracks (0.16.2)

An optional second text track has its own selection/timing and narration preference. The existing single-track route stays authoritative; bitmap tracks and active live recognition have separate availability limits. This is not hard-subtitle OCR or two arbitrary subtitle renderers. 3D text protection is hidden and forced off in this release, including persisted enabled settings.

## Below-screen placement

Eligible flat and curved 2D, SBS/TB and spatial video can place text or bitmap subtitles below the screen. The toggle is last in subtitle styles and defaults off. Since 0.19.4, your last choice carries over when you change videos or restart the player, regardless of per-file privacy settings. Compatible playback modes reuse the existing track timing and styles. Immersive projection uses its own subtitle layout.

屏下字幕开关位于字幕样式末尾，默认关闭，适用于兼容的平面／曲面 2D、SBS／TB 与空间视频。从 0.19.4 起，换片或重启播放器后沿用上次选择，与逐片配置隐私设置无关。兼容模式沿用原有的字幕同步与样式。沉浸投影使用自己的字幕布局。

## Ephemeral cast captions (0.16.5)

Eligible seekable DLNA cast audio can enable live recognition/translation manually. A new cast defaults off; decoder/3D/passthrough revisions keep the same cast identity and its in-memory cues, including cues recovered after progress arrived before presentation. Casts do not become durable file history, full-film jobs or persistent cue caches. Existing language/runtime preparation, translation network and source-access limits remain; not every live stream or cast source is seekable.

外挂字幕选择器支持默认带入片名的文件名过滤，并按网盘／目录能力搜索。投屏听译每次新会话默认关闭，字幕仅本会话；模式变化不应丢失当前会话，不写成逐片历史或持久全片任务。

0.16.7 allows configuring listening/narration preferences while off without starting inference or translation. Existing resource/source/interaction gates still control activation. Audio processed ahead and current/future cue counts are separate feedback; audio lead does not establish subtitle coverage. Waiting and sustained empty-result messages describe available cues, not inferred silence or repaired recognition accuracy.

## 0.18.8 recognition and narration

Japanese look-ahead and whole-film tasks use Silero speech segments with the existing Moonshine recognition runtime. Live captions tolerate short playback-position delays and reduce duplicates. Subtitle narration reuses voice prompts and stops retries after a cue's speech deadline. Users can choose the downloadable SenseVoice model for Japanese on demand. Recordings, transcripts, diagnostic exports and model weights remain excluded.

## 0.18.9 translation scheduling and transport

Live and whole-film translation prioritize upcoming captions, preserve completed translations after seeking and reuse HTTP(S) connections. Imminent untranslated lines can use the existing Edge route while other requests use Bing. Recognized text and selected languages are sent to those services; media audio/video and local logs are not uploaded by this flow. Provider availability and timeouts still apply. The transport has local-server tests; no private transcript, network report or manual real-provider probe is exported.

## Online subtitle search

Search by title and language. For a TV series, supply the season and episode to narrow the results. Select a result to download it for offline use. Searching uses an online service and is separate from on-device speech recognition. The public client uses the reserved host subtitles.example.invalid. Set your own relay in SubtitleSearchClient.kt before testing network searches. The APK client expects the /v1/subtitles/ routes. No relay deployment configuration or credentials are distributed.
