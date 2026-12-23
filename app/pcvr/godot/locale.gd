extends RefCounted

# Keep the common catalog authoritative. Add the Windows-only messages here.
const STRINGS := {
	"Drawing saved to user_data":["涂鸦已保存到 user_data","塗鴉已儲存到 user_data","描画を user_data に保存しました"],
	"This 3D format cannot be paired on Windows":["Windows 版暂不支持此格式的双眼配对","Windows 版暫不支援此格式的雙眼配對","Windows 版ではこの形式の左右映像をペアにできません"],
	"Windows is connected to this server with another account":["Windows 已用其他账号连接此服务器","Windows 已用其他帳號連線至此伺服器","Windows は別のアカウントで接続中です"],
	"Check the SMB account and permissions":["请检查 SMB 账号和权限","請檢查 SMB 帳號和權限","SMB アカウントと権限を確認してください"],
	"SMB server or share not found":["找不到 SMB 服务器或共享目录","找不到 SMB 伺服器或共用目錄","SMB サーバーまたは共有が見つかりません"],
	"Proxy unavailable":["代理不可用","代理伺服器無法使用","プロキシを利用できません"],
	"Connection failed":["连接失败","連線失敗","接続できませんでした"],
	"Dolby Vision colors need hardware decoding on this film":["这部杜比视界影片正在用软件解码，颜色无法还原","這部杜比視界影片正在用軟體解碼，色彩無法還原","このドルビービジョン動画はソフトウェア再生中のため、色を正しく再現できません"],
	"Server unavailable":["无法连接服务器","無法連線至伺服器","サーバーに接続できません"],
	"Folder unavailable":["无法打开文件夹","無法開啟資料夾","フォルダーを開けません"],
	"Folder too large":["文件夹过大","資料夾過大","フォルダーが大きすぎます"],
	"Too many files in this folder":["文件夹内文件过多","資料夾內檔案過多","フォルダー内のファイルが多すぎます"],
	"Too many active transfers":["传输任务过多，请稍后重试","傳輸工作過多，請稍後再試","転送中の項目が多すぎます。後でもう一度お試しください"],
	"Authorization failed":["授权失败","授權失敗","認証に失敗しました"],
	"Sign-in canceled":["已取消登录","已取消登入","ログインをキャンセルしました"],
	"WebView2 unavailable":["无法使用 WebView2","無法使用 WebView2","WebView2 を利用できません"],
	"WebView2 Runtime unavailable":["请安装 WebView2 运行时","請安裝 WebView2 執行階段","WebView2 ランタイムをインストールしてください"],
	"Browser unavailable":["无法打开浏览器","無法開啟瀏覽器","ブラウザーを開けません"],
	"Browser timeout":["浏览器响应超时","瀏覽器回應逾時","ブラウザーの応答がタイムアウトしました"],
	"This PC cannot decode both eyes in time. Playing in 2D":["这台电脑来不及解码双眼画面，已改为 2D 播放","這台電腦來不及解碼雙眼畫面，已改為 2D 播放","この PC では両目の映像のデコードが間に合わないため、2D で再生します"],
	"The second eye cannot be decoded. Playing in 2D":["另一只眼的画面无法解码，已改为 2D 播放","另一隻眼的畫面無法解碼，已改為 2D 播放","もう片方の目の映像をデコードできないため、2D で再生します"],
	"Only Blu-ray images play from the network. Copy other disc images to this computer.":["网络上的光盘镜像只支持蓝光，其他光盘请复制到电脑上播放","網路上的光碟映像只支援藍光，其他光碟請複製到電腦上播放","ネットワーク上のディスクイメージは Blu-ray のみ再生できます。ほかのディスクは PC にコピーしてください"],
	"DVD unavailable":["无法打开光盘","無法開啟光碟","ディスクを開けません"],
	"DVD read failed":["读取光盘失败","讀取光碟失敗","ディスクを読み取れません"],
	"Seek failed":["跳转失败","跳轉失敗","シークに失敗しました"],
	"Unable to load subtitles":["无法加载字幕","無法載入字幕","字幕を読み込めません"],
	"Desktop video decoder could not be loaded":["视频解码器加载失败","影片解碼器載入失敗","動画デコーダーを読み込めません"],
	"Desktop video decoder is not installed":["未安装视频解码器","未安裝影片解碼器","動画デコーダーがありません"],
	"Desktop video decoder unavailable":["视频解码器不可用","影片解碼器無法使用","動画デコーダーを利用できません"],
	"Local video unavailable":["无法打开本地视频","無法開啟本機影片","ローカル動画を開けません"],
	"Video could not be decoded or contains no video track":["无法解码或没有视频轨道","無法解碼或沒有影片軌道","デコードできないか、映像トラックがありません"],
	"Video file is empty or invalid":["视频文件为空或无效","影片檔案空白或無效","動画ファイルが空か無効です"],
	"Audio file conflict":["音频文件名冲突","音訊檔名衝突","音声ファイル名が重複しています"],
	"Web video":["网页视频","網頁影片","ウェブ動画"],
	"Unavailable on Windows":["Windows 版暂不支持","Windows 版暫不支援","Windows 版では未対応です"],
	"This video is larger than 8K. The pictures in between cannot be drawn in time.":["视频大于 8K，来不及补帧。","影片大於 8K，來不及補幀。","8K を超える動画はフレーム補間が間に合いません。"],
	"Using CPU":["已切换到 CPU","已切換到 CPU","CPU に切り替えました"],
	"3D unavailable":["无法启用 3D","無法啟用 3D","3D を有効にできません"],
	"AI unavailable":["无法启用 AI 抠像","無法啟用 AI 去背","AI 切り抜きを有効にできません"],
	"Library update failed":["更新媒体库失败","更新媒體庫失敗","ライブラリを更新できません"],
	"Choose a folder":["请选择文件夹","請選擇資料夾","フォルダーを選択してください"],
	"3. Copy the file to Downloads, then import it":["3. 将文件复制到“下载”文件夹，再点导入","3. 將檔案複製到「下載」資料夾，再點匯入","3. ファイルを「ダウンロード」にコピーしてからインポートします"],
}


# Exact shared keys only. Do not substitute words in server replies or file names.
const WINDOWS := {
	"Headset only":["Unavailable on Windows","Windows 版暂不支持","Windows 版暫不支援","Windows 版では未対応です"],
	"Not supported by this headset":["Unavailable on Windows","Windows 版暂不支持","Windows 版暫不支援","Windows 版では未対応です"],
	"Start Thru3D-PCVR.exe":["Start Thru3D-PCVR.exe","请从 Thru3D-PCVR.exe 启动","請從 Thru3D-PCVR.exe 啟動","Thru3D-PCVR.exe から起動してください"],
	"Connect your headset and start the OpenXR runtime.\nEsc to exit":["Connect your headset and start the OpenXR runtime.\nEsc to exit","请连接头显并启动 OpenXR 运行时。\n按 Esc 退出","請連接頭戴裝置並啟動 OpenXR 執行階段。\n按 Esc 退出","ヘッドセットを接続して OpenXR ランタイムを起動してください。\nEsc で終了"],
	"Scene is too detailed for this headset":["Scene is too detailed for this PC","场景过于复杂，电脑无法载入","場景過於複雜，電腦無法載入","この PC ではシーンが複雑すぎて読み込めません"],
	"The headset's storage is full. Free up some space and try again.":["Free up disk space and try again.","磁盘空间不足，请清理后重试","磁碟空間不足，請清理後重試","ディスクの空き容量を増やしてから、もう一度お試しください"],
	"Large folders may slow down the headset.":["Large folders may take longer to open.","大文件夹可能需要更长时间打开","大型資料夾可能需要較長時間開啟","大きいフォルダーは開くのに時間がかかる場合があります"],
	"Sent straight to the headset over your Wi-Fi. An empty key keeps the one already saved.":["Sent directly to this PC on your network. Leave the key blank to keep the saved key.","通过局域网直接传到这台电脑。密钥留空时保留原值。","透過區域網路直接傳到這台電腦。金鑰留空時保留原值。","ローカルネットワークでこの PC に直接送信します。キーを空欄にすると保存済みのキーを使います。"],
	"Connect the headset to Wi-Fi first":["Connect this PC to the network first","请先将电脑连入局域网","請先將電腦連入區域網路","PC をローカルネットワークに接続してください"],
	"localhost is this headset. Enter the computer's IP":["localhost points to this PC. Check the server address.","localhost 指向这台电脑，请检查服务地址","localhost 指向這台電腦，請檢查服務位址","localhost はこの PC を指します。サーバーのアドレスを確認してください"],
	"DirectML / CPU":["DirectML falls back to CPU if GPU inference fails.","显卡推理失败时，DirectML 会回退到 CPU。","顯示卡推論失敗時，DirectML 會退回 CPU。","GPU で推論できない場合、DirectML から CPU に切り替えます。"],
}

static func merge(catalog: Dictionary) -> Dictionary:
	var languages := ["zh","zh_Hant","ja"]
	for i in languages.size():
		var lang: String = languages[i]
		if not catalog.has(lang): catalog[lang] = {}
		for key in STRINGS:
			if not catalog[lang].has(key): catalog[lang][key] = STRINGS[key][i]
	var order := ["en","zh","zh_Hant","ja"]
	for i in order.size():
		var lang: String = order[i]
		if not catalog.has(lang): catalog[lang] = {}
		for key in WINDOWS: catalog[lang][key] = WINDOWS[key][i]
	return catalog
