# LanTouchPad 新版：并装与发布

| 安装类型 | Android 包名 | 桌面显示 | 更新 |
| --- | --- | --- | --- |
| 已发布旧版 | `online.yuxiboy.lan_touch_pad` | LanTouchPad | 不改动 |
| 新版正式包 | `online.yuxiboy.lantouchpad.next` | LanTouchPad 新版 | 独立更新通道 |
| 新版预览包 | `online.yuxiboy.lantouchpad.next.preview` | LanTouchPad 预览 | 不使用正式更新通道 |

旧版可保留并正常使用。手机端的设置不会自动迁移；按旧版相同方式重新扫描或填写电脑 IPv4 地址即可。Windows 接收程序和局域网协议不需要变更。同一个 Windows 接收端仍然每次只接受一个连接，切换手机端版本前先退出当前远控连接。

预览：`cd mobile` 后运行 `flutter build apk --debug`，从 `build/app/outputs/flutter-apk/app-debug.apk` 取包。预览包使用调试签名，**不要上传到正式下载站，也不要把调试密钥当发布密钥**。正式包可另外安装，无需覆盖预览包。

## 首次正式发布

1. 在持久且由你控制的电脑上，用 PowerShell 7 运行 `scripts/build-android.ps1 -Flutter <flutter.bat 路径> -InitializeSigningKey`。这只为从未正式发布的新包生成新密钥。`mobile/android/key-next.properties` 和 `mobile/android/app/lantouchpad-next-release.jks` 都不要提交；正式包第一次发给用户之前，将两者分别做加密备份并核对能恢复。后续发布**不要再加** `-InitializeSigningKey`，缺少密钥时先恢复备份。
2. 在至少一台安装旧版的 Android 手机上安装新包，确认两个图标都在、旧版不受影响、新版可以连接 Windows。保留原有旧版安装包及下载链接。
3. 先将 `dist/LanTouchPad-New-<版本>.apk` 上传到 `https://yuxiboy.online/downloads/lantouchpad/next/LanTouchPad-New-<版本>.apk`，确认 200 响应和正确的 SHA-256。再在下载页新增独立的「LanTouchPad 新版」链接，不替换旧版文件。
4. APK 可下载后，原子替换 `https://yuxiboy.online/lantouchpad/update-next.json`，内容来自 `dist/update-next.json`，设置 `Content-Type: application/json` 和 `Cache-Control: no-cache`。可选择香港或广州作为源站，但保持现有域名与路径，客户端不跟随重定向。

## 以后发布

递增 `mobile/pubspec.yaml` 中的版本名和 `versionCode`，不复用已发布文件名。用同一个新签名构建，先上传 APK，再上传更新清单。清单含 `schemaVersion`（1）、`applicationId`（必须是新正式包名）、`versionName`、整数 `versionCode` 和 64 位十六进制 `sha256`。旧包的清单和 APK 不应放到新通道。更新发现后由用户决定要不要下载，最终安装由 Android 确认。

发布后用更低版本的新版实测检查更新、下载、校验和安装。Android 8+ 首次需允许 LanTouchPad 新版安装应用。断网或清单不可用不应影响触控板。若发布有误，原子替换清单为以下“撤回”内容（HTTP 200，保持不缓存），随后用更高版本修复，不向客户端推送较低的版本：

```json
{"schemaVersion":1,"applicationId":"online.yuxiboy.lantouchpad.next","releaseAvailable":false}
```

每次点击安装时，客户端都重新确认清单仍提供同一版本号、版本代码和 SHA-256。撤回或替换会让旧下载失去安装入口；网络故障会暂缓安装，不影响触控板，也不会删除用户已安装的版本。已经交给系统安装器或下载到 App 外的副本无法通过清单收回。

## 发布前验收

- 在另一台受控环境恢复加密备份，用测试包核对公开证书指纹。正式签名材料不得提交到 Git。
- 检查正式包名和证书的注册状态（以目标市场及设备适用的 Android 开发者验证规则为准）。保留旧 App，实测网站首装及同签名 N → N+1；包含拒绝安装权限、进入系统设置后返回、以及重试。测试更新清单不要放到公共路径。
- 记录送测 APK 的提交、版本、正式证书指纹和 SHA-256。上传完全相同的文件，核对 HTTPS 下载的摘要，再发布对应清单。不要在上传时重新打包。
