extends RefCounted

# Keep the common catalog authoritative. Add the Windows-only messages here.
const STRINGS := {
	"Click here to use\nthe mouse and keyboard":["点一下这里\n用鼠标和键盘操作","點一下這裡\n用滑鼠和鍵盤操作","ここをクリックして\nマウスとキーボードで操作","Haz clic aquí para usar\nel ratón y el teclado","여기를 클릭하면\n마우스와 키보드로 조작","Hier klicken, um Maus\nund Tastatur zu nutzen"],
	"Using the mouse\nAlt+Tab to release":["正在用鼠标操作\n按 Alt+Tab 放开","正在用滑鼠操作\n按 Alt+Tab 放開","マウスで操作中\nAlt+Tab で解除","Usando el ratón\nAlt+Tab para soltarlo","마우스로 조작 중\nAlt+Tab으로 해제","Maus wird verwendet\nAlt+Tab gibt sie frei"],
	"Mouse speed":["鼠标灵敏度","滑鼠靈敏度","マウスの感度","Velocidad del ratón","마우스 감도","Mausgeschwindigkeit"],
	"Use the mouse right after starting":["启动后直接使用鼠标","啟動後直接使用滑鼠","起動後すぐにマウスを使う","Usar el ratón al iniciar","시작 후 바로 마우스 사용","Maus gleich nach dem Start nutzen"],
	"Off: click the player's window on the desktop to use the mouse":["关闭时，点一下桌面上的播放器窗口才用鼠标","關閉時，點一下桌面上的播放器視窗才用滑鼠","オフのときは、デスクトップのプレーヤーのウィンドウをクリックするとマウスを使えます","Desactivado: haz clic en la ventana del reproductor en el escritorio para usar el ratón","끄면 바탕화면의 플레이어 창을 클릭해야 마우스를 사용합니다","Aus: Klicke auf dem Desktop auf das Playerfenster, um die Maus zu nutzen"],
	"Add from folder":["从文件夹安装","從資料夾安裝","フォルダーから追加","Añadir desde carpeta","폴더에서 추가","Aus Ordner hinzufügen"],
	"Choose the extension's folder":["选择扩展所在的文件夹","選擇擴充套件所在的資料夾","拡張機能のフォルダーを選択","Elige la carpeta de la extensión","확장 기능 폴더 선택","Ordner der Erweiterung wählen"],
	"To use extensions, set “%s” to “%s”.":["要使用扩展，请把“%s”设为“%s”","要使用擴充套件，請將「%s」設為「%s」","拡張機能を使うには「%s」を「%s」にしてください","Para usar extensiones, pon “%s” en “%s”.","확장 기능을 사용하려면 “%s”을(를) “%s”(으)로 설정하세요","Für Erweiterungen „%s“ auf „%s“ stellen."],
	"%s found no headset":["%s 没有找到头显","%s 沒有找到頭戴裝置","%s：ヘッドセット未検出","%s no encontró ningún visor","%s: 헤드셋을 찾을 수 없음","%s hat kein Headset gefunden"],
	"%s is not ready":["%s 没有准备好","%s 尚未就緒","%s の準備ができていません","%s no está listo","%s: 준비되지 않음","%s ist nicht bereit"],
	"%s could not start the headset picture":["%s 无法启动头显画面","%s 無法啟動頭戴裝置畫面","%s でヘッドセットの映像を開始できません","%s no pudo iniciar la imagen del visor","%s: 헤드셋 화면을 시작할 수 없음","%s konnte das Headset-Bild nicht starten"],
	"No working VR software found on this PC":["这台电脑没有可用的 VR 软件","這台電腦沒有可用的 VR 軟體","この PC で使用できる VR ソフトがありません","No hay software de VR disponible en esta PC","이 PC에서 사용할 수 있는 VR 소프트웨어가 없음","Keine funktionierende VR-Software auf diesem PC gefunden"],
	"SteamVR is open, but this PC uses other VR software":["SteamVR 已打开，但电脑默认用的是别的 VR 软件","SteamVR 已開啟，但電腦預設使用其他 VR 軟體","SteamVR は起動中ですが、この PC の既定は別の VR ソフトです","SteamVR está abierto, pero esta PC usa otro software de VR","SteamVR이 열려 있지만 이 PC는 다른 VR 소프트웨어를 사용합니다","SteamVR läuft, aber dieser PC nutzt andere VR-Software"],
	"The headset disconnected":["头显已断开","頭戴裝置已中斷連線","ヘッドセットの接続が切れました","El visor se desconectó","헤드셋 연결이 끊겼습니다","Headset getrennt"],
	"Connect your headset, then try again.":["连接好头显后重试","連接好頭戴裝置後重試","ヘッドセットを接続して、もう一度お試しください","Conecta el visor y reintenta.","헤드셋을 연결한 뒤 다시 시도하세요.","Headset verbinden und erneut versuchen."],
	"To use SteamVR, open it first.":["用 SteamVR 时请先打开它","使用 SteamVR 時請先開啟它","SteamVR を使う場合は先に起動してください","Para usar SteamVR, ábrelo antes.","SteamVR을 사용하려면 먼저 실행하세요.","Für SteamVR dieses zuerst starten."],
	"Open SteamVR, then try again.":["打开 SteamVR 后重试","開啟 SteamVR 後重試","SteamVR を起動して、もう一度お試しください","Abre SteamVR y reintenta.","SteamVR을 실행한 뒤 다시 시도하세요.","SteamVR starten und erneut versuchen."],
	"Restart the VR software and update the graphics driver, then try again.":["重启 VR 软件并更新显卡驱动后重试","重新啟動 VR 軟體並更新顯示卡驅動程式後重試","VR ソフトを再起動し、グラフィックドライバーを更新して、もう一度お試しください","Reinicia el software de VR, actualiza el controlador gráfico y reintenta.","VR 소프트웨어를 다시 시작하고 그래픽 드라이버를 업데이트한 뒤 다시 시도하세요.","VR-Software neu starten, Grafiktreiber aktualisieren und erneut versuchen."],
	"Start Thru3D without administrator rights, or make SteamVR the OpenXR runtime in SteamVR Settings > OpenXR.":["不要用管理员身份启动播放器，或在 SteamVR 设置 → OpenXR 里将 SteamVR 设置为 OpenXR 运行时","請勿以系統管理員身分啟動播放器，或在 SteamVR 設定 → OpenXR 將 SteamVR 設為 OpenXR 執行階段","管理者権限なしで起動するか、SteamVR の設定 → OpenXR で SteamVR を OpenXR ランタイムに設定してください","Inicia Thru3D sin permisos de administrador o elige SteamVR como runtime de OpenXR en Ajustes de SteamVR > OpenXR.","관리자 권한 없이 Thru3D를 실행하거나 SteamVR 설정 > OpenXR에서 SteamVR을 OpenXR 런타임으로 지정하세요.","Thru3D ohne Administratorrechte starten oder SteamVR unter SteamVR-Einstellungen > OpenXR als OpenXR-Laufzeit festlegen."],
	"Room passthrough color":["房间透视的抠像颜色","房間透視的去背顏色","パススルーに使うキーカラー","Color para ver la habitación","방 투시용 색","Farbe für die Raumansicht"],
	"Green":["绿色","綠色","グリーン","Verde","녹색","Grün"],
	"Magenta":["洋红","洋紅","マゼンタ","Magenta","마젠타","Magenta"],
	"Use the same key color in the streaming app.\nSteamVR: Settings > Play Area > Per-Application Video Settings > Key Content\n(not listed? The headset needs Steam Link 2.1 or later, on Quest in the beta channel)\nALVR: Video > Passthrough > RGB Chroma Key\nVirtual Desktop: VR passthrough":["请在串流软件里选同样的颜色。\nSteamVR：设置 → 游玩范围 → 按应用程序视频设置 → 色键内容\n（没有这一项：头显的 Steam Link 要 2.1 以上，Quest 用测试通道）\nALVR：Video → Passthrough → RGB Chroma Key\nVirtual Desktop：VR passthrough","請在串流軟體裡選同樣的顏色。\nSteamVR：設定 → 遊玩範圍 → 個別應用程式影像設定 → 色鍵內容\n（沒有這一項：頭顯的 Steam Link 要 2.1 以上，Quest 用測試頻道）\nALVR：Video → Passthrough → RGB Chroma Key\nVirtual Desktop：VR passthrough","ストリーミングアプリでも同じ色を選んでください。\nSteamVR：設定 → プレイエリア → アプリケーションごとの動画設定 → キーコンテンツ\n（項目がない場合：ヘッドセット側に Steam Link 2.1 以降が必要です。Quest ではベータチャンネル）\nALVR：Video → Passthrough → RGB Chroma Key\nVirtual Desktop：VR passthrough","Usa el mismo color en la app de streaming.\nSteamVR: Ajustes > Zona de juego > Ajustes de video por aplicación > Key Content\n(¿No aparece? El visor necesita Steam Link 2.1 o posterior; en Quest, en el canal beta)\nALVR: Video > Passthrough > RGB Chroma Key\nVirtual Desktop: VR passthrough","스트리밍 앱에서도 같은 색을 선택하세요.\nSteamVR: 설정 > 플레이 공간 > 애플리케이션별 비디오 설정 > Key Content\n(항목이 없으면 헤드셋에 Steam Link 2.1 이상이 필요합니다. Quest는 베타 채널)\nALVR: Video > Passthrough > RGB Chroma Key\nVirtual Desktop: VR passthrough","In der Streaming-App dieselbe Farbe wählen.\nSteamVR: Einstellungen > Spielbereich > Videoeinstellungen pro Anwendung > Key Content\n(Nicht vorhanden? Das Headset braucht Steam Link 2.1 oder neuer, bei Quest im Beta-Kanal)\nALVR: Video > Passthrough > RGB Chroma Key\nVirtual Desktop: VR passthrough"],
	"Drawing saved to user_data":["涂鸦已保存到 user_data","塗鴉已儲存到 user_data","描画を user_data に保存しました","Dibujo guardado en user_data","그림을 user_data에 저장했습니다","Zeichnung in user_data gespeichert"],
	"This 3D format cannot be paired on Windows":["Windows 版暂不支持此格式的双眼配对","Windows 版暫不支援此格式的雙眼配對","Windows 版ではこの形式の左右映像をペアにできません","En Windows no se pueden emparejar los dos ojos de este formato 3D","Windows에서는 이 3D 형식의 두 눈 영상을 짝지을 수 없습니다","Dieses 3D-Format lässt sich unter Windows nicht paaren"],
	"Windows uses another account for this server. Sign out of Windows, then try again":["Windows 已用其他账号连接此服务器，请注销 Windows 后重试","Windows 已用其他帳號連線至此伺服器，請登出 Windows 後再試","Windows は別のアカウントで接続中です。Windows からサインアウトして再試行してください","Windows ya usa otra cuenta en este servidor. Cierra sesión en Windows y vuelve a intentarlo","Windows가 다른 계정으로 이 서버에 연결되어 있습니다. Windows에서 로그아웃한 후 다시 시도하세요","Windows verwendet für diesen Server ein anderes Konto. Bei Windows abmelden und erneut versuchen"],
	"Check the SMB account and permissions":["请检查 SMB 账号和权限","請檢查 SMB 帳號和權限","SMB アカウントと権限を確認してください","Revisa la cuenta SMB y los permisos","SMB 계정과 권한을 확인하세요","SMB-Konto und Berechtigungen prüfen"],
	"SMB server or share not found":["找不到 SMB 服务器或共享目录","找不到 SMB 伺服器或共用目錄","SMB サーバーまたは共有が見つかりません","No se encontró el servidor o recurso compartido SMB","SMB 서버 또는 공유 폴더를 찾을 수 없습니다","SMB-Server oder Freigabe nicht gefunden"],
	"Proxy unavailable":["代理不可用","代理伺服器無法使用","プロキシを利用できません","Proxy no disponible","프록시를 사용할 수 없음","Proxy nicht verfügbar"],
	"Connection failed":["连接失败","連線失敗","接続できませんでした","Falló la conexión","연결 실패","Verbindung fehlgeschlagen"],
	"Dolby Vision colors need hardware decoding on this film":["这部杜比视界影片正在用软件解码，颜色无法还原","這部杜比視界影片正在用軟體解碼，色彩無法還原","このドルビービジョン動画はソフトウェア再生中のため、色を正しく再現できません","Los colores Dolby Vision de esta película requieren decodificación por hardware","이 영화의 Dolby Vision 색상은 하드웨어 디코딩이 필요합니다","Die Dolby-Vision-Farben dieses Films brauchen Hardware-Dekodierung"],
	"Server unavailable":["无法连接服务器","無法連線至伺服器","サーバーに接続できません","Servidor no disponible","서버를 사용할 수 없음","Server nicht verfügbar"],
	"Folder unavailable":["无法打开文件夹","無法開啟資料夾","フォルダーを開けません","Carpeta no disponible","폴더를 사용할 수 없음","Ordner nicht verfügbar"],
	"The Recycle Bin cannot hold this. Delete it in Windows":["回收站放不下，请在 Windows 里删除","資源回收筒放不下，請在 Windows 中刪除","ごみ箱に入りません。Windows で削除してください","No cabe en la Papelera de reciclaje. Elimínalo en Windows","휴지통에 넣을 수 없습니다. Windows에서 삭제하세요","Passt nicht in den Papierkorb. In Windows löschen"],
	"Moves to the Recycle Bin":["移到回收站","移到資源回收筒","ごみ箱に移動します","Se mueve a la Papelera de reciclaje","휴지통으로 이동합니다","Wird in den Papierkorb verschoben"],
	"Folder too large":["文件夹过大","資料夾過大","フォルダーが大きすぎます","Carpeta demasiado grande","폴더가 너무 큼","Ordner zu groß"],
	"Too many files in this folder":["文件夹内文件过多","資料夾內檔案過多","フォルダー内のファイルが多すぎます","Demasiados archivos en esta carpeta","폴더에 파일이 너무 많음","Zu viele Dateien in diesem Ordner"],
	"Too many active transfers":["传输任务过多，请稍后重试","傳輸工作過多，請稍後再試","転送中の項目が多すぎます。後でもう一度お試しください","Demasiadas transferencias activas","진행 중인 전송이 너무 많음","Zu viele aktive Übertragungen"],
	"Authorization failed":["授权失败","授權失敗","認証に失敗しました","Falló la autorización","인증 실패","Autorisierung fehlgeschlagen"],
	"Sign-in canceled":["已取消登录","已取消登入","ログインをキャンセルしました","Inicio de sesión cancelado","로그인 취소됨","Anmeldung abgebrochen"],
	"WebView2 unavailable":["无法使用 WebView2","無法使用 WebView2","WebView2 を利用できません","WebView2 no disponible","WebView2를 사용할 수 없음","WebView2 nicht verfügbar"],
	"WebView2 Runtime unavailable":["请安装 WebView2 运行时","請安裝 WebView2 執行階段","WebView2 ランタイムをインストールしてください","Instala WebView2 Runtime","WebView2 런타임을 설치하세요","WebView2 Runtime installieren"],
	"Browser unavailable":["无法打开浏览器","無法開啟瀏覽器","ブラウザーを開けません","Navegador no disponible","브라우저를 사용할 수 없음","Browser nicht verfügbar"],
	"Browser timeout":["浏览器响应超时","瀏覽器回應逾時","ブラウザーの応答がタイムアウトしました","El navegador no responde","브라우저 응답 시간 초과","Browser antwortet nicht"],
	"This PC cannot decode both eyes in time. Playing in 2D":["这台电脑来不及解码双眼画面，已改为 2D 播放","這台電腦來不及解碼雙眼畫面，已改為 2D 播放","この PC では両目の映像のデコードが間に合わないため、2D で再生します","Esta PC no alcanza a decodificar los dos ojos. Se reproduce en 2D","이 PC는 두 눈 영상을 제때 디코딩할 수 없어 2D로 재생합니다","Dieser PC dekodiert beide Augen nicht schnell genug. Wiedergabe in 2D"],
	"The second eye cannot be decoded. Playing in 2D":["另一只眼的画面无法解码，已改为 2D 播放","另一隻眼的畫面無法解碼，已改為 2D 播放","もう片方の目の映像をデコードできないため、2D で再生します","No se puede decodificar el segundo ojo. Se reproduce en 2D","다른 쪽 눈 영상을 디코딩할 수 없어 2D로 재생합니다","Das zweite Auge lässt sich nicht dekodieren. Wiedergabe in 2D"],
	"This PC could not decode both lenses of this DJI video at once. Export it as a 360 video in the DJI Mimo app instead.":["这台电脑无法同时解码这段大疆视频的两个镜头。请先在 DJI Mimo 应用里导出为 360 视频再播放","這台電腦無法同時解碼這段 DJI 影片的兩個鏡頭。請先在 DJI Mimo 應用程式裡匯出為 360 影片再播放","この PC ではこの DJI 動画の 2 つのレンズを同時にデコードできません。DJI Mimo アプリで 360 動画に書き出して再生してください","Esta PC no pudo decodificar las dos lentes de este video de DJI. Expórtalo como video 360 en la app DJI Mimo.","이 PC는 이 DJI 동영상의 두 렌즈를 동시에 디코딩할 수 없습니다. DJI Mimo 앱에서 360 동영상으로 내보낸 뒤 재생하세요.","Dieser PC konnte die beiden Objektive dieses DJI-Videos nicht dekodieren. Stattdessen in der App DJI Mimo als 360-Video exportieren."],
	"This PC could not decode both lenses of this Insta360 video. Play the .lrv file with the same date and time instead.":["这台电脑无法同时解码这部影石原片的两个镜头。请播放同一时间的 .lrv 文件","這台電腦無法同時解碼這部 Insta360 原片的兩個鏡頭。請播放同一時間的 .lrv 檔案","この PC では Insta360 原本の 2 つのレンズを同時にデコードできません。同じ日時の .lrv ファイルを再生してください","Esta PC no pudo decodificar las dos lentes de este video de Insta360. Reproduce el archivo .lrv con la misma fecha y hora.","이 PC는 이 Insta360 동영상의 두 렌즈를 디코딩할 수 없습니다. 날짜와 시간이 같은 .lrv 파일을 재생하세요.","Dieser PC konnte die beiden Objektive dieses Insta360-Videos nicht dekodieren. Stattdessen die .lrv-Datei mit gleichem Datum und gleicher Uhrzeit abspielen."],
	"Folder contains read-only files":["文件夹中有只读文件，无法删除","資料夾中有唯讀檔案，無法刪除","読み取り専用のファイルが含まれているため削除できません","La carpeta contiene archivos de solo lectura","폴더에 읽기 전용 파일이 있음","Ordner enthält schreibgeschützte Dateien"],
	"DVD unavailable":["无法打开光盘","無法開啟光碟","ディスクを開けません","No se puede abrir el disco","디스크를 열 수 없음","Disc nicht verfügbar"],
	"DVD read failed":["读取光盘失败","讀取光碟失敗","ディスクを読み取れません","No se pudo leer el disco","디스크를 읽을 수 없습니다","Disc konnte nicht gelesen werden"],
	"Seek failed":["跳转失败","跳轉失敗","シークに失敗しました","Falló el salto","이동 실패","Springen fehlgeschlagen"],
	"Unable to load subtitles":["无法加载字幕","無法載入字幕","字幕を読み込めません","No se pudieron cargar los subtítulos","자막을 불러올 수 없습니다","Untertitel konnten nicht geladen werden"],
	"Desktop video decoder could not be loaded":["视频解码器加载失败","影片解碼器載入失敗","動画デコーダーを読み込めません","No se pudo cargar el decodificador de video","동영상 디코더를 불러올 수 없습니다","Videodecoder konnte nicht geladen werden"],
	"Desktop video decoder is not installed":["未安装视频解码器","未安裝影片解碼器","動画デコーダーがありません","El decodificador de video no está instalado","동영상 디코더가 설치되어 있지 않음","Videodecoder ist nicht installiert"],
	"Desktop video decoder unavailable":["视频解码器不可用","影片解碼器無法使用","動画デコーダーを利用できません","Decodificador de video no disponible","동영상 디코더를 사용할 수 없음","Videodecoder nicht verfügbar"],
	"Local video unavailable":["无法打开本地视频","無法開啟本機影片","ローカル動画を開けません","Video local no disponible","로컬 동영상을 사용할 수 없음","Lokales Video nicht verfügbar"],
	"Video could not be decoded or contains no video track":["无法解码或没有视频轨道","無法解碼或沒有影片軌道","デコードできないか、映像トラックがありません","No se pudo decodificar o no contiene pista de video","디코딩할 수 없거나 영상 트랙이 없습니다","Nicht dekodierbar oder keine Videospur vorhanden"],
	"Video file is empty or invalid":["视频文件为空或无效","影片檔案空白或無效","動画ファイルが空か無効です","El archivo de video está vacío o no es válido","동영상 파일이 비어 있거나 올바르지 않음","Videodatei ist leer oder ungültig"],
	"Audio file conflict":["音频文件名冲突","音訊檔名衝突","音声ファイル名が重複しています","Conflicto de nombre del archivo de audio","오디오 파일 이름 충돌","Konflikt bei der Audiodatei"],
	"Web video":["网页视频","網頁影片","ウェブ動画","Video web","웹 동영상","Webvideo"],
	"Unavailable on Windows":["Windows 版暂不支持","Windows 版暫不支援","Windows 版では未対応です","No disponible en Windows","Windows에서 사용할 수 없음","Unter Windows nicht verfügbar"],
	"This video is larger than 8K. The pictures in between cannot be drawn in time.":["视频大于 8K，来不及补帧。","影片大於 8K，來不及補幀。","8K を超える動画はフレーム補間が間に合いません。","Este video supera 8K. No da tiempo a interpolar fotogramas.","8K보다 큰 동영상이라 프레임 보간이 제때 되지 않습니다.","Dieses Video ist größer als 8K. Zwischenbilder werden nicht rechtzeitig fertig."],
	"Using CPU":["已切换到 CPU","已切換到 CPU","CPU に切り替えました","Usando la CPU","CPU 사용 중","CPU wird verwendet"],
	"3D unavailable":["无法启用 3D","無法啟用 3D","3D を有効にできません","3D no disponible","3D를 사용할 수 없음","3D nicht verfügbar"],
	"AI unavailable":["无法启用 AI 抠像","無法啟用 AI 去背","AI 切り抜きを有効にできません","Recorte con IA no disponible","AI 인물 분리를 사용할 수 없음","KI-Freistellung nicht verfügbar"],
	"Library update failed":["更新媒体库失败","更新媒體庫失敗","ライブラリを更新できません","No se pudo actualizar la biblioteca","라이브러리 업데이트 실패","Mediathek konnte nicht aktualisiert werden"],
	"Choose a folder":["请选择文件夹","請選擇資料夾","フォルダーを選択してください","Elige una carpeta","폴더를 선택하세요","Ordner wählen"],
	"3. Copy the file to Downloads, then import it":["3. 将文件复制到“下载”文件夹，再点导入","3. 將檔案複製到「下載」資料夾，再點匯入","3. ファイルを「ダウンロード」にコピーしてからインポートします","3. Copia el archivo a Descargas e impórtalo","3. 파일을 다운로드 폴더에 복사한 뒤 가져오세요","3. Datei in „Downloads“ kopieren, dann importieren"],
}


# Exact shared keys only. Do not substitute words in server replies or file names.
const WINDOWS := {
	"Headset only":["Unavailable on Windows","Windows 版暂不支持","Windows 版暫不支援","Windows 版では未対応です","No disponible en Windows","Windows에서 사용할 수 없음","Unter Windows nicht verfügbar"],
	"Not supported by this headset":["Unavailable on Windows","Windows 版暂不支持","Windows 版暫不支援","Windows 版では未対応です","No disponible en Windows","Windows에서 사용할 수 없음","Unter Windows nicht verfügbar"],
	"Start Thru3D-PCVR.exe":["Start Thru3D-PCVR.exe","请从 Thru3D-PCVR.exe 启动","請從 Thru3D-PCVR.exe 啟動","Thru3D-PCVR.exe から起動してください","Inicia Thru3D-PCVR.exe","Thru3D-PCVR.exe를 실행하세요","Thru3D-PCVR.exe starten"],
	"Scene is too detailed for this headset":["Scene is too detailed for this PC","场景过于复杂，电脑无法载入","場景過於複雜，電腦無法載入","この PC ではシーンが複雑すぎて読み込めません","La escena es demasiado detallada para esta PC","이 PC에는 너무 정밀한 공간","Szene ist zu detailliert für diesen PC"],
	"The headset's storage is full. Free up some space and try again.":["Free up disk space and try again.","磁盘空间不足，请清理后重试","磁碟空間不足，請清理後重試","ディスクの空き容量を増やしてから、もう一度お試しください","Libera espacio en el disco y reintenta.","디스크 공간을 확보한 뒤 다시 시도하세요.","Speicherplatz freigeben und erneut versuchen."],
	"Connect a gamepad to this headset by Bluetooth or USB":["Connect a gamepad to this PC by Bluetooth or USB","请用蓝牙或 USB 把手柄连到这台电脑，连上后自动接管","請用藍牙或 USB 將控制器連到這台電腦，連上後自動接管","コントローラーを Bluetooth か USB でこの PC に接続してください。接続後、自動で切り替わります","Conecta un mando a esta PC por Bluetooth o USB; se activará solo","블루투스나 USB로 컨트롤러를 이 PC에 연결하세요. 연결되면 자동으로 전환됩니다","Gamepad per Bluetooth oder USB mit diesem PC verbinden, es übernimmt dann automatisch"],
	"PS5 controller: hold Create + PS until its light flashes":["PS5 controller: hold Create + PS until its light flashes, then pair it with this PC","PS5 手柄：同时按住 Create 键和 PS 键，直到灯条快闪，再到这台电脑的蓝牙设置里配对","PS5 控制器：同時按住 Create 鍵和 PS 鍵，直到燈條快閃，再到這台電腦的藍牙設定配對","PS5 コントローラー：クリエイト + PS を点滅するまで長押しし、この PC の Bluetooth でペアリング","Mando de PS5: mantén Crear + PS hasta que parpadee y vincúlalo a esta PC","PS5 컨트롤러: 만들기 버튼과 PS 버튼을 불빛이 깜빡일 때까지 누른 뒤 이 PC의 블루투스 설정에서 페어링하세요","PS5-Controller: Create + PS halten, bis das Licht blinkt, dann mit diesem PC koppeln"],
	"This DLNA server was not found. Make sure it is turned on and on the same network as the headset, then try again.":["This DLNA server was not found. Make sure it is turned on and on the same network as this PC, then try again.","没有找到这台 DLNA 服务器。请确认它已开机，并且和这台电脑在同一个网络，然后重试。","找不到這台 DLNA 伺服器。請確認它已開機，並且和這台電腦在同一個網路，然後重試。","この DLNA サーバーが見つかりません。電源が入っていて、この PC と同じネットワークにあることを確認してから、もう一度お試しください。","No se encontró este servidor DLNA. Comprueba que esté encendido y en la misma red que esta PC y vuelve a intentarlo.","이 DLNA 서버를 찾을 수 없습니다. 서버가 켜져 있고 이 PC와 같은 네트워크에 있는지 확인한 후 다시 시도하세요.","Dieser DLNA-Server wurde nicht gefunden. Prüfe, ob er eingeschaltet ist und im selben Netzwerk wie dieser PC ist, und versuche es dann erneut."],
	"Large folders may slow down the headset.":["Large folders may take longer to open.","大文件夹可能需要更长时间打开","大型資料夾可能需要較長時間開啟","大きいフォルダーは開くのに時間がかかる場合があります","Las carpetas grandes pueden tardar más en abrirse.","큰 폴더는 여는 데 시간이 더 걸릴 수 있습니다.","Große Ordner brauchen evtl. länger zum Öffnen."],
	"Sent straight to the headset over your Wi-Fi. An empty key keeps the one already saved.":["Sent directly to this PC on your network. Leave the key blank to keep the saved key.","通过局域网直接传到这台电脑。密钥留空时保留原值。","透過區域網路直接傳到這台電腦。金鑰留空時保留原值。","ローカルネットワークでこの PC に直接送信します。キーを空欄にすると保存済みのキーを使います。","Se envía directo a esta PC por tu red. Si dejas la clave vacía, se conserva la guardada.","네트워크를 통해 이 PC로 바로 전송됩니다. 키를 비워 두면 저장된 키를 유지합니다.","Wird über dein Netzwerk direkt an diesen PC gesendet. Ein leerer Schlüssel behält den gespeicherten."],
	"Connect the headset to Wi-Fi first":["Connect this PC to the network first","请先将电脑连入局域网","請先將電腦連入區域網路","PC をローカルネットワークに接続してください","Conecta antes esta PC a la red","먼저 이 PC를 네트워크에 연결하세요","Diesen PC zuerst mit dem Netzwerk verbinden"],
	"localhost is this headset. Enter the computer's IP":["localhost points to this PC. Check the server address.","localhost 指向这台电脑，请检查服务地址","localhost 指向這台電腦，請檢查服務位址","localhost はこの PC を指します。サーバーのアドレスを確認してください","localhost es esta PC. Revisa la dirección del servidor.","localhost는 이 PC입니다. 서버 주소를 확인하세요.","localhost ist dieser PC. Serveradresse prüfen."],
	"DirectML / CPU":["DirectML falls back to CPU if GPU inference fails.","显卡推理失败时，DirectML 会回退到 CPU。","顯示卡推論失敗時，DirectML 會退回 CPU。","GPU で推論できない場合、DirectML から CPU に切り替えます。","Si falla la GPU, DirectML pasa a la CPU.","GPU 추론에 실패하면 DirectML이 CPU로 전환합니다.","Schlägt die GPU fehl, wechselt DirectML zur CPU."],
}

# The order the messages above are written in. A language they lack shows the English of this version.
const ORDER := ["en","zh","zh_Hant","ja","es","ko","de"]

## Adds this version's messages to one language's shared texts.
static func merge(language: String,texts: Dictionary) -> Dictionary:
	var at := ORDER.find(language)
	if at>0:
		for key in STRINGS:
			if not texts.has(key): texts[key] = STRINGS[key][at-1]
	for key in WINDOWS: texts[key] = WINDOWS[key][maxi(0,at)]
	return texts
