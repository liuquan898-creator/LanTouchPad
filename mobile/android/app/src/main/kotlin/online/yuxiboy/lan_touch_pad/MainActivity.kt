package online.yuxiboy.lan_touch_pad

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var appUpdate: AppUpdate? = null
    private var voice: HoldToTalk? = null
    private var transfer: TransferBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        appUpdate = AppUpdate(this, flutterEngine.dartExecutor.binaryMessenger)
        flutterEngine.platformViewsController.registry.registerViewFactory("online.yuxiboy.lantouchpad/keyboard-input", KeyboardInputFactory(flutterEngine.dartExecutor.binaryMessenger))
        val controls = getSharedPreferences("controls", MODE_PRIVATE)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "online.yuxiboy.lantouchpad/device")
        voice = HoldToTalk(this, channel)
        transfer = TransferBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        channel.setMethodCallHandler { call, result ->
            if (call.method == "keepAwake") {
                if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                result.success(null)
            } else if (call.method == "voiceInput") {
                voice?.start(result)
            } else if (call.method == "hasDoubaoKey") {
                result.success(voice?.hasDoubaoKey == true)
            } else if (call.method == "setDoubaoKey") {
                voice?.saveDoubaoKey(call.arguments as String?, result)
            } else if (call.method == "openDoubaoConsole") {
                try {
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(
                        "https://console.volcengine.com/speech/new/setting/apikeys?projectName=default"
                    )))
                    result.success(null)
                } catch (_: ActivityNotFoundException) {
                    result.error("unavailable", "Browser not found", null)
                } catch (_: SecurityException) {
                    result.error("denied", "Cannot open browser", null)
                }
            } else if (call.method == "stopVoiceInput") {
                voice?.stop(cancel = call.arguments == true)
                result.success(null)
            } else if (call.method == "getLastDevice") {
                val name = controls.getString("lastDeviceName", null)
                val ip = controls.getString("lastDeviceIp", null)
                result.success(if (ip == null || name == null) null else mapOf("name" to name, "ip" to ip))
            } else if (call.method == "setLastDevice") {
                controls.edit()
                    .putString("lastDeviceName", call.argument<String>("name"))
                    .putString("lastDeviceIp", call.argument<String>("ip"))
                    .apply()
                result.success(null)
            } else if (call.method == "openVoiceSettings") {
                val settings = Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", packageName, null)
                )
                try {
                    startActivity(settings)
                    result.success(null)
                } catch (_: ActivityNotFoundException) {
                    result.error("unavailable", "App settings not found", null)
                } catch (_: SecurityException) {
                    result.error("denied", "Cannot open app settings", null)
                }
            } else if (call.method == "getScrollSpeed") {
                result.success(controls.getFloat("scrollSpeed", 2f).toDouble())
            } else if (call.method == "setScrollSpeed") {
                val speed = (call.arguments as? Number)?.toDouble()
                if (speed == null || !speed.isFinite() || speed < .5 || speed > 5) {
                    result.error("invalid_speed", "Scroll speed must be between 0.5 and 5", null)
                } else {
                    controls.edit()
                        .putFloat("scrollSpeed", speed.toFloat()).apply()
                    result.success(null)
                }
            } else result.notImplemented()
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (transfer?.onResult(requestCode, resultCode, data) != true) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onPause() {
        voice?.stop(cancel = true)
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        transfer?.close()
        transfer = null
        voice?.close()
        voice = null
        appUpdate?.close()
        appUpdate = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
