package online.yuxiboy.lan_touch_pad

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.Executors
import javax.net.ssl.HttpsURLConnection

class UpdateFileProvider : FileProvider()

internal class AppUpdate(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "online.yuxiboy.lantouchpad/update")
    private val worker = Executors.newSingleThreadExecutor()
    private var busy = false
    private var prepared: File? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "versionCode" -> result.success(version(installed()))
                "download" -> {
                    val name = call.argument<String>("versionName")
                    val code = call.argument<Int>("versionCode")
                    val sha = call.argument<String>("sha256")
                    if (busy || name == null || !VERSION.matches(name) ||
                        code == null || code !in 1..2_100_000_000 ||
                        sha == null || !SHA256.matches(sha)
                    ) {
                        result.error("invalid_update", "Invalid update or another download is active", null)
                    } else {
                        busy = true
                        prepared = null
                        worker.execute {
                            val file = runCatching { download(name, code.toLong(), sha) }.getOrNull()
                            activity.runOnUiThread {
                                busy = false
                                prepared = file
                                if (file != null) result.success(null)
                                else result.error("download_failed", "Could not download or verify APK", null)
                            }
                        }
                    }
                }
                "install" -> {
                    try {
                        result.success(install())
                    } catch (_: Exception) {
                        result.error("install_failed", "Could not open Android installer", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
    }

    @Suppress("DEPRECATION")
    private fun installed(): PackageInfo =
        activity.packageManager.getPackageInfo(activity.packageName, signingFlags())

    @Suppress("DEPRECATION")
    private fun signingFlags(): Int = if (Build.VERSION.SDK_INT >= 28) {
        PackageManager.GET_SIGNING_CERTIFICATES
    } else {
        PackageManager.GET_SIGNATURES
    }

    @Suppress("DEPRECATION")
    private fun signers(info: PackageInfo) = if (Build.VERSION.SDK_INT >= 28) {
        info.signingInfo?.apkContentsSigners?.toSet().orEmpty()
    } else {
        info.signatures?.toSet().orEmpty()
    }

    @Suppress("DEPRECATION")
    private fun version(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun download(name: String, code: Long, sha: String): File {
        require(activity.packageName == "online.yuxiboy.lantouchpad.next")
        val current = installed()
        require(code > version(current))
        val directory = File(activity.cacheDir, "lan-touch-pad-updates")
        check(directory.isDirectory || directory.mkdirs())
        val apk = File(directory, "LanTouchPad-New-$name.apk")
        val temporary = File.createTempFile("download-", ".apk", directory)
        try {
            val connection = URL("https://yuxiboy.online/downloads/lantouchpad/next/${apk.name}")
                .openConnection() as HttpsURLConnection
            val digest = MessageDigest.getInstance("SHA-256")
            try {
                connection.instanceFollowRedirects = false
                connection.connectTimeout = 10_000
                connection.readTimeout = 15_000
                connection.setRequestProperty("Accept-Encoding", "identity")
                check(connection.responseCode == 200)
                val length = connection.getHeaderField("Content-Length")?.toLongOrNull()
                require(length == null || length in 1..MAX_APK_BYTES)
                val deadline = SystemClock.elapsedRealtime() + 5 * 60 * 1000
                connection.inputStream.use { input ->
                    temporary.outputStream().buffered().use { output ->
                        val buffer = ByteArray(64 * 1024)
                        var total = 0L
                        while (true) {
                            check(!Thread.currentThread().isInterrupted && SystemClock.elapsedRealtime() < deadline)
                            val read = input.read(buffer)
                            if (read < 0) break
                            total += read
                            require(total <= MAX_APK_BYTES)
                            digest.update(buffer, 0, read)
                            output.write(buffer, 0, read)
                        }
                        check(total > 0 && (length == null || total == length))
                    }
                }
            } finally {
                connection.disconnect()
            }
            check(digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xff) } == sha)
            val archive = activity.packageManager.getPackageArchiveInfo(temporary.path, signingFlags())
                ?: error("Invalid APK")
            check(archive.packageName == activity.packageName && version(archive) == code && archive.versionName == name)
            val installedSigners = signers(current)
            check(installedSigners.isNotEmpty() && signers(archive) == installedSigners)
            check(temporary.renameTo(apk))
            directory.listFiles()?.filter { it != apk }?.forEach { it.delete() }
            return apk
        } finally {
            temporary.delete()
        }
    }

    @Suppress("DEPRECATION")
    private fun install(): Boolean {
        val apk = prepared?.takeIf { it.isFile } ?: error("No verified APK")
        if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")))
            return false
        }
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updatefiles", apk)
        activity.startActivity(Intent(Intent.ACTION_INSTALL_PACKAGE, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        return true
    }

    private companion object {
        val VERSION = Regex("[0-9]{1,6}\\.[0-9]{1,6}\\.[0-9]{1,6}")
        val SHA256 = Regex("[a-f0-9]{64}")
        const val MAX_APK_BYTES = 200L * 1024 * 1024
    }
}
