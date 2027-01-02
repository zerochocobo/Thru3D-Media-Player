# Windows PCVR 测试版

[English](PCVR.md) · [架构](ARCHITECTURE.md) · [接口对照](PCVR_BINDINGS.md)

Windows x64 电脑通过 OpenXR 直接运行播放器，需要已连接的头显和可用的 OpenXR 运行时。要把电脑画面串流到头显上的 Android 播放器，请参阅[连接电脑](BUILD.md#pc-streaming)。

## 目录与装配

| 目录 | 用途 |
| --- | --- |
| [app/godot](../app/godot) | 共享播放器、场景、着色器、输入和译文 |
| [app/pcvr](../app/pcvr) | Windows 入口、平台适配、解码器扩展、启动器与 PC 更新记录 |
| [tools/pcvr](../tools/pcvr) | 本机核对、工程装配与打包 |
| [app/pcvr/tests](../app/pcvr/tests) 和 [tests/pcvr](../tests/pcvr) | 引擎内用例与宿主机测试 |

Windows 构建在 `build/pcvr/<RunId>/app/godot` 装配共享工程副本，运行 `flat.py` 中的改写，并把 Windows 脚本挂到 `res://pcvr/` 下。平台差异优先在 Windows 适配层实现，一体机工程须保持独立。PC 版装配时以 `app/pcvr/release_notes.json` 替换一体机更新记录，两端分别维护四语快照。

## 本机核对

在 Windows 上准备 Python 和 Git，从仓库根目录运行下列命令。下载步骤会校验网页视频依赖并缓存到 `tmp/pcvr-web-video/`。隔离测试需要读取其中的嵌入式 Python 压缩包，清空缓存后请重新运行下载步骤。

```powershell
python -B tools/pcvr/check_shared.py --list
python -B tools/pcvr/parity.py --pinned
python -B tools/pcvr/test_parity.py
python -B tools/pcvr/web_video.py --download
python -B tools/pcvr/test_isolation.py
```

修改共享脚本后，运行 `check_shared.py --base HEAD`，逐项检查 `REVIEW` 对应的 `flat.py` 代码，先修复 `BROKEN` 再装配。同步清单记录已评审的公开目录指纹、版本和 Android 接口签名。提交影响输入的改动后，可运行 `python -B tools/pcvr/parity.py --candidate`，检查 `build/output/pcvr/parity-candidate.json` 的差异，再同步维护 `tools/pcvr/parity.json` 和[接口对照](PCVR_BINDINGS.md)。参数数量一致只能说明接口形式匹配。

## 构建与运行

准备 Godot 4.7.2 stable 及配套 Windows x86_64 导出模板、PowerShell、Visual Studio 2022 C++ Build Tools 和 Windows SDK。完整播放器需要[桌面解码器源码](../third_party/desktop-video)、FFmpeg、Windows 辅助进程与相应工具链，详见 [decoder.py](../tools/pcvr/decoder.py)、[companions.py](../tools/pcvr/companions.py) 和 [vault/toolchain.json](../app/pcvr/vault/toolchain.json)。分发前请查看[第三方声明](../third_party/README.md)。

本仓库提供源码。[场景与体验资源](EXTERNAL_RESOURCES.md)、[模型输入](MODELS.md) 和原生依赖须另行准备。Debug 同看功能另需 WebRTC 扩展。按 Git 版本装配时从指定提交读取已跟踪的输入，请在隔离的本机副本中准备所需文件，不要把凭据、权重和二进制文件提交到公开仓库。通过本机核对后仍需构建播放器。

```powershell
./tools/Build-PCVR.ps1 -Mode Preview -StageOnly
./tools/Build-PCVR.ps1 -Mode Player -Source Revision -Revision HEAD -BuildType Release
```

第一条命令用预览模式检查工程装配。第二条命令还会构建解码器，需要完整依赖。将 `build/output/pcvr/<RunId>/` 下的压缩包完整解压，保留与 `Thru3D-PCVR.exe` 同级的 `runtime/`，启动 OpenXR 后运行播放器。桌面组件需要 Visual C++ x64 运行库和 WebView2。Debug 和 Release 均默认使用现代版，可在“设置 → 显示 → 界面布局”中切换到经典版。

## 功能范围与隐私

Windows 支持 WebView2、海报浏览、PDF 与漫画、影石原片和网络光盘镜像。部分未加密的 DVD、蓝光可用光盘菜单，暂不支持 BD-J 和 3D 蓝光菜单。要透出真实房间，请先在串流软件中开启色键抠像。Windows 版在显卡硬解时支持杜比视界 Profile 7 FEL，可通过 WebDAV 或网盘播放未加密的 VIDEO_TS 和 BDMV 文件夹。WebView2 支持隐私窗口、按网站清除数据，以及从商店或本机文件夹安装兼容的 Edge 扩展。安装前可查看权限。双眼 VR180 视频支持自动垂直校正。系统窗口模式和倒放仅适用于一体机。Firefox 扩展和空间相机录像仅适用于一体机。建议用可丢弃的媒体测试文件操作。本机删除移到回收站，共享文件夹中的删除可能无法撤销。 Windows 版还支持「银河演唱会」、大疆 Osmo 360 系列 .osv 视频、影石 ONE X 和 ONE X2 的 .insp 全景照片，以及本地 YouTube 360°（EAC）视频。网页 VR 仅在 Quest 版提供。

在桌面上单击播放器窗口即可用鼠标和键盘操作，按 Alt+Tab 释放鼠标。可在「设置 → 操作 → 按键映射」调整灵敏度和按键。打开影片时会应用音轨与字幕首选语言。

`user_data/` 保存设置、浏览器数据和缓存，请勿分享。公开源码的场景下载列表和诊断上传地址均为空，Windows 上传客户端在未配置地址时直接返回停用状态。上传测试使用本机回环服务。分享本地诊断文件前请检查内容。

## 声音和人像抠图

Windows 版与一体机共用环绕声滤镜和场景参数。5.1 和 7.1 音轨默认开启「环绕立体声」。「跟随场景」按银幕和音箱的位置播放，也适用于立体声音轨。可分别设置全局偏好、单部影片和音乐。耳部响应数据的来源与许可见 [SADIE / Resonance Audio](../third_party/player-licenses/resonance-audio-ears.txt)。转头时声音可保持在场景中的原位，支持听辨选耳和 360° 方向音频。

P512、P640 和 P768 分别使用 512、640 和 768 像素的方形输入。模型权重需另行提供，文件名和哈希见 `tools/pcvr/inference.py`。

新截图、录像和循环片段保存在 `user_data/Captures`，旧文件位置不变。CloudDrive2 等虚拟盘支持生成预览图和整片听译。在影片旁保存字幕时只会新建文件，不会覆盖已有字幕。

A-B 循环片段从 A 点开始播放。保存立体或 180°/360° 影片片段时，播放器会写入格式标记，便于其他播放器识别。

可在播放栏倒放本机和 SMB 影片，倒放时不播放声音，也不显示字幕和弹幕。使用多声道音箱时，先在 Windows 中配置 5.1 或 7.1 声道，再在播放器中开启音箱输出。

构建照片转 3D 模型的增强功能时，将 `THRU3D_MNN_SOURCE` 指向 MNN 3.6.1 源码目录，并将 CMake 和 Ninja 加入 PATH。详见 `tools/pcvr/portrait.py`。人像模型需自行提供。
