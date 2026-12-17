# Android 发布与更新

Android 1.0.8 起，启动时自动检查更新；设备列表页也可以手动检查。只提示高于已安装 **versionCode** 的版本。用户点击下载后应用检查 APK 的 SHA-256、包名、版本和发布签名；点击安装后由 Android 确认。Android 8+ 首次需要在系统设置中允许 LanTouchPad 安装应用，回到应用后再点安装。老版本需要从下载页手动安装一次支持自动更新的版本，Windows 接收端无需更新。

## 发布顺序

1. 使用此前发布 APK 的原始签名密钥，在本机恢复 `mobile/android/key.properties` 和密钥文件。不上传或共享密钥。每次发布都递增 `mobile/pubspec.yaml` 中的 `versionName` 和 `versionCode`；不复用已发布的 APK 文件名。
2. 运行 `scripts/build-android.ps1`，它会在 `dist/` 生成 `LanTouchPad-<版本>.apk` 和 `update.json`。不要在 APK 构建或校验失败后发布旧清单。
3. 先将 APK 上传至现有 HTTPS 下载源 `https://yuxiboy.online/downloads/lantouchpad/LanTouchPad-<版本>.apk`。香港或广州服务器均可作为源，但对客户端维持同一域名和路径。验证公网返回 200 和正确的 SHA-256；客户端不会跟随重定向。
4. APK 可用后，原子替换 `https://yuxiboy.online/lantouchpad/update.json`，该 URL 应返回 JSON、`Cache-Control: no-cache`，不要套用 APK 的长期缓存。正式包首次上线时，同步将下载页的 Android 链接切换到此包，让旧用户可先手动升级一次。
5. 用较早的自动更新版实测：发现新版、暂缓、下载、校验、权限设置返回及确认安装。再测试断网和移除清单：检查失败不得阻断触控板。版本回滚不能向手机推送更低的 versionCode；应先撤掉错误清单，修复后发布更高版本。

清单为 UTF-8 JSON，仅包含 `schemaVersion`（固定为 1）、`versionName`（例如 `1.0.8`）、整数 `versionCode`、64 位十六进制 `sha256`。APK 文件名由版本名拼出，不接受清单指定的任意下载 URL。
