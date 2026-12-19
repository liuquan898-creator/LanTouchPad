# LanTouchPad

Android 手机通过局域网控制 Windows 鼠标，输入文字，传输图片和文件，并复制电脑剪贴板文字。鼠标和键盘免配对，文件与剪贴板首次使用需要配对。

## 下载

- 下载页面（支持一键复制链接）：https://yuxiboy.online/lantouchpad/
- Android APK：https://yuxiboy.online/downloads/lantouchpad/LanTouchPad-1.0.0.apk
- Windows 安装包：https://yuxiboy.online/downloads/lantouchpad/LanTouchPad-Setup-1.0.0-win-x64.exe

## 使用

1. 在 Windows 10/11 x64 上安装 PC 程序。PC 1.0.4 起安装 LocalSystem 系统服务，默认勾选随系统自动启动，登录前即可接收手机连接；登录后启动托盘管理界面。安装程序包含 .NET 运行时，无需保存 Windows 密码，并添加仅允许本地子网的防火墙规则。安装和服务管理需要管理员权限。
2. 电脑和 Android 手机连接同一局域网，启动 PC 程序。
3. 首次打开 Android APP，点击扫描到的电脑名称，或点右上角的连接 IP，填写电脑的 IPv4 地址。手机会记住最后成功连接的电脑名称和局域网 IP。下次打开自动连接，若 5 秒内未连上或名称不符，会返回设备列表。电脑 IP 改变后重新点选一次即可。主动返回列表可以切换电脑。
4. 在触控区中央单指滑动移动鼠标，轻点左键，连续轻点双击。单指按住约 0.45 秒后会轻震并显示提示。
   - **右键**。保持不动，到 1 秒时自动点击一次右键。轻震后直接松手也能点击右键。右键触发后先抬手再开始下一次操作。双指轻点同样是右键。
   - **拖选**。轻震后、右键触发前开始滑动，按住左键拖选。也可以轻点一次后在 300 毫秒内再次按住拖选。松手时默认发送 Ctrl+C 复制到电脑剪贴板，取消手势或断线不会触发复制。
   - **滚动**。双指上下滑动滚动。左右两侧的淡色窄条是滚轮区，单指上下滑动即可滚动。手势按起点锁定，从中央滑到边缘仍可移动或拖选。
5. 轻点触控板底部的大键盘键，进入独立的多行编辑页。输入框下方并排显示「填入」和「发送」，键盘弹出后两个按钮仍在键盘上方。成功后自动收起键盘并返回触控板。若等待确认期间已开始编辑下一条，编辑页保持打开。点击左上角返回或顶部的「收起」会保留草稿。长按顶部键盘键可以继续追加语音。
   - **填入**只把草稿输入电脑当前聚焦的输入框。
   - **发送**在电脑确认收到文字后再按一次回车。草稿为空时只按回车，方便先填入、再提交。手机输入法的发送、完成和回车行为相同。若未收到确认，应用会恢复草稿并取消排队的回车，不会自动重发。
   - **语音输入**按住底部键盘键，看到“正在听…”后说话。停顿时可以继续说，松手后把结果追加到手机草稿。首次使用请允许 LanTouchPad 在使用期间访问麦克风，然后重新按住。默认在手机上离线识别中文。取消手势、断开电脑连接或离开应用会取消本次听写。确认草稿后再点“填入”或“发送”，超过单条消息上限的文字会分段发送。
   - 支持中文、多行粘贴和表情。手机键盘的退格、向前 Delete 会同步到电脑，即使手机草稿为空。编辑中文候选字时不发送删除。下方另有退格、回车、Tab 和方向键。
6. 关闭 PC 窗口后保留托盘，托盘可打开窗口或退出，窗口内可暂停接收和切换开机自启。
7. APP 右上角设置可独立调节指针速度和滚轮速度。滚轮默认 2 倍速（相对于 Android 1.0.5），可在 0.5～5 倍之间调整，同时作用于两侧边缘和双指滚动；滚轮设置保存在手机上，重启和重新连接后仍然生效。

## 文件与剪贴板

1. 安装 Windows 1.0.5 后，在开始菜单或托盘打开「LanTouchPad 文件传输」。也可保留已安装的 1.0.4 接收服务，用普通用户身份单独运行 `LanTouchPad.Transfer.exe`。传输助手只在登录并解锁的当前用户桌面工作。使用便携版时，重启电脑后需要再次打开助手。
2. 在手机触控板右上角点文件夹图标。确认手机与电脑显示的 12 位电脑标识相同，在电脑点「生成配对码」，将 6 位数字输入手机。配对码两分钟内有效，最多尝试五次，关闭窗口即作废。成功后可以关闭窗口，传输助手会留在托盘。
3. **发图片、发文件**通过 Android 系统选择器上传，最多一次 30 个，电脑存入「下载 / LanTouchPad」。同名文件会自动编号。传输不会把文件路径输入电脑当前窗口。
4. **从电脑下载**可以从桌面、下载、文档、图片、手机传入或盘符进入，点文件并确认后保存到手机「下载 / LanTouchPad」。Android 9 及更早版本由系统询问保存位置。双向单个文件最大 200 MiB。传输时保持手机应用在前台。
5. **复制电脑剪贴板**把当前文字复制到手机。可按电脑单独开启「自动同步剪贴板」，此后在触控板或文字输入页停留时，电脑新复制的文字会替换手机剪贴板。默认关闭，单次最多 10 万个 UTF-16 单元。图片和文件请用传输入口。

**授权范围**　配对手机可以浏览并下载当前 Windows 用户有权读取的本地固定盘和可移动盘中的普通文件，读取剪贴板文字，上传到收件夹。隐藏项、系统项、点开头的名称、链接和网络路径不开放。请只配对自己的手机。在传输助手点「取消手机授权」可撤销访问，配对新手机也会替换旧授权。请注意原有免验证鼠标与键盘仍可操作 Windows 桌面，只在可信局域网使用。

## 使用豆包语音（可选）

1. 在[豆包语音新版控制台](https://console.volcengine.com/speech/new/setting/apikeys?projectName=default)选择「豆包流式语音识别模型 2.0」小时版，领取试用或开通服务，复制该项目的豆包语音 API Key。可参考[官方快速入门](https://docs.volcengine.com/docs/doubao-voice/quick-start-new-console?lang=zh)和[计费说明](https://docs.volcengine.com/docs/doubao-voice/billing-instructions?lang=zh)。
2. 在设备列表点麦克风图标，或在电脑控制页点右上角「设置 → 豆包语音」。粘贴密钥并点「保存并启用豆包」。应用使用 Android Keystore 加密保存密钥，密钥不会发给局域网电脑。首次按住键盘键时会向火山引擎鉴权。
3. 底部键盘键显示「豆包」时，长按期间采集的声音会通过加密连接实时传到火山引擎识别，可能按音频时长计费。松手后等待最后一次校正，应用不保存录音。取消会停止传输、舍弃本次识别结果，已上传的部分仍可能计费。网络或鉴权失败时保留原草稿。需要恢复离线输入时，在同一设置页选择「移除密钥，切回离线识别」。

## 网络与系统限制

- 按需求免验证，网络中的其他设备可以直接控制电脑。仅在可信局域网使用；不用时可暂停或退出。控制数据以局域网明文传输。
- IPv4 发现使用 UDP 45831，控制使用 TCP/WebSocket 45832。同一时刻仅一个手机控制，第二个连接被拒绝。服务端只接受私有 IPv4、链路本地 IPv4 和回环地址，拒绝浏览器 Origin 请求。
- 文件和剪贴板使用独立的 TLS 连接。电脑助手主动连接当前控制手机的 TCP 45833，不增加 Windows 入站防火墙规则。手机用 Android Keystore 加密保存按电脑证书区分的授权凭据。电脑服务不会处理传输文件或剪贴板内容。
- 路由器的访客隔离、AP 隔离、VPN 和广播屏蔽会影响发现；隔离导致无法互访时，手动 IP 也无法连接。
- PC 1.0.4 的服务在当前物理控制台会话启动 SYSTEM 输入进程，专用输入线程跟随普通桌面、登录和锁屏等输入桌面；锁屏期间无需先解锁电脑才能连接。仍需正确的 Windows 密码或 PIN，不会绕过认证。BitLocker 开机解密等 Windows 启动前的界面不受支持；要求 Ctrl+Alt+Delete 的安全注意序列不能通过普通键盘模拟。没有改变 Windows 安全策略或自动登录设置。远程桌面（RDP）会话不在此版本支持范围内。
- PC 1.0.3 的正常移动保留原来的相对输入和 Windows 鼠标加速，仅在持续移动指令约 100 毫秒仍未改变光标位置时启用系统光标定位恢复。恢复模式沿用近期观察到的移动倍率，支持多显示器和负坐标桌面；手机端仍可调整指针速度。窗口边框拖动支持缩放，移动窗口和调整大小时不自动复制。
- 输入被 Windows 拒绝或光标移动受限时，状态会记录到 `%LOCALAPPDATA%\LanTouchPad\input-diagnostics.jsonl`，托盘菜单“输入诊断日志”可以打开。日志包含程序名、输入桌面和光标状态，不包含输入文字。仅本机可读取 `http://127.0.0.1:45832/diagnostics`；具体软件的弹窗兼容性仍需实测。
- 文本功能向当前焦点发送 Unicode 键盘输入，不读取目标输入框内容，也不替换整段原文。个别游戏或自行处理键盘的应用可能不支持 Unicode 输入。
- 移动端切到后台会释放鼠标并断开，回到前台自动重连。网络异常时服务器最多 10 秒释放按住的鼠标。控制期间手机保持亮屏。
- APK 使用本地专用发布密钥签名；Windows 安装包未购买商业代码签名证书。

## 开发与构建

`mobile/` 是 Flutter Android APP，`pc/` 是 .NET 8 WinForms + Kestrel 接收端，`transfer/` 是登录用户运行的文件传输助手，`installer/` 是 Inno Setup 安装脚本，`website/` 是静态下载页面。

需要 Flutter 3.32.8 或兼容版本、JDK 21、Android SDK 36、.NET 8 SDK、Inno Setup 6。

Android 构建会从 [Vosk 官方模型库](https://alphacephei.com/vosk/models) 获取中文模型 `vosk-model-small-cn-0.22`（约 42 MB），校验 SHA-256 后打入 APK。离线构建可将原始 ZIP 预先放在仓库的 `.tools/vosk-chinese.zip`。语音组件许可见 [voice-licenses.txt](mobile/android/app/src/main/assets/voice-licenses.txt)。

```powershell
# 首次生成或更新图标
./scripts/generate-assets.ps1

# Android：使用新版发布密钥生成 APK 与新版更新清单
./scripts/build-android.ps1 -Flutter 'C:\path\to\flutter.bat'

# Windows：包含运行时的独立程序和安装包
./scripts/build-windows.ps1 -Iscc 'C:\Program Files (x86)\Inno Setup 6\ISCC.exe'

# PC 本机开发
dotnet build pc -c Release
dotnet build transfer -c Release
dotnet run --project tests/TransferSmoke -c Release
Start-Process 'pc\bin\Release\net8.0-windows\LanTouchPad.exe' -Verb RunAs

# 手势测试
cd mobile
flutter analyze
flutter test

# 真实 Windows 输入测试，需 PC 服务已启动且桌面可交互
cd ..
dotnet build tests/DesktopSmoke -c Release
Start-Process 'tests\DesktopSmoke\bin\Release\net8.0-windows\DesktopSmoke.exe' -Verb RunAs

# 使用独立端口和独立接收端，手机无需断开连接
Start-Process 'tests\DesktopSmoke\bin\Release\net8.0-windows\DesktopSmoke.exe' -ArgumentList '--isolated' -Verb RunAs
```

真实输入测试前请先断开手机连接。测试会新建独立窗口，点击窗口内的输入区使其获得焦点后，验证中文、表情、多行、管理员模态窗口的鼠标与键盘输入、拖选复制和断线释放，结果位于测试输出目录的 `smoke-report.txt`。测试期间不要操作鼠标键盘。测试不连接真实手机；跨 Wi-Fi 的设备发现仍需真机验收。

输出文件在 `dist/`，不提交二进制产物。**新版请加密备份 `mobile/android/app/lantouchpad-next-release.jks` 和 `mobile/android/key-next.properties`**，后续 APK 更新必须使用同一密钥。这两个文件均已加入 Git 忽略，不能提交或公开。

Windows 服务架构、验证和排查见 [docs/windows-service.md](docs/windows-service.md)。

## Android 自动更新

Android 新版使用独立包名，可以和旧版同时安装。原触控功能兼容旧接收端，文件与剪贴板需要 Windows 传输助手。预览包、签名备份和服务器发布流程见 [Android 并装与更新](docs/android-updates.md)。

## 协议

协议和手动联调示例见 [docs/protocol.md](docs/protocol.md)。APK、Windows 安装包和校验文件部署在服务器已有 HTTPS 静态目录中，不启动新的公开服务。
