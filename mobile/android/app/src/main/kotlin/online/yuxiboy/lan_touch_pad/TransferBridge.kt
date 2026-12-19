package online.yuxiboy.lan_touch_pad

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.IOException
import java.net.SocketTimeoutException
import java.util.concurrent.Executors

internal class TransferBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "online.yuxiboy.lantouchpad/transfer")
    private val worker = Executors.newSingleThreadExecutor()
    private val resolver = activity.contentResolver
    private val settings = activity.getSharedPreferences("transfer", Activity.MODE_PRIVATE)
    private data class Job(val call: MethodCall, val result: MethodChannel.Result, val socket: TransferSocket = TransferSocket())
    private var active: Job? = null
    private var picker: Job? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "cancel" -> { cancel(); result.success(null) }
                "syncId" -> result.success(settings.getString(call.argument<String>("pc"), null))
                "setSync" -> {
                    val pc = call.argument<String>("pc")!!
                    settings.edit().putString(pc, call.argument<String>("id")).apply()
                    result.success(null)
                }
                "status", "pair", "list", "get", "put", "clipboard", "watch" -> {
                    if (active != null) {
                        result.error("busy", "还有任务正在进行", null)
                        return@setMethodCallHandler
                    }
                    val job = Job(call, result)
                    active = job
                    when {
                        call.method == "put" -> {
                            val images = call.argument<Boolean>("images") == true
                            val intent = if (images && Build.VERSION.SDK_INT >= 33) {
                                Intent(MediaStore.ACTION_PICK_IMAGES).apply {
                                    type = "image/*"
                                    putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, minOf(30, MediaStore.getPickImagesMaxLimit()))
                                }
                            } else {
                                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = if (images) "image/*" else "*/*"
                                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                                }
                            }
                            pick(job, intent)
                        }
                        call.method == "get" && Build.VERSION.SDK_INT < 29 -> {
                            val name = call.argument<String>("path")!!.substringAfterLast('/')
                            pick(job, Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = mime(name)
                                putExtra(Intent.EXTRA_TITLE, name)
                            })
                        }
                        else -> execute(job, emptyList())
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun pick(job: Job, intent: Intent) {
        picker = job
        try {
            activity.startActivityForResult(intent, PICK)
        } catch (_: Exception) {
            picker = null
            active = null
            job.result.error("picker", "无法打开系统文件选择器", null)
        }
    }

    fun onResult(request: Int, result: Int, data: Intent?): Boolean {
        if (request != PICK) return false
        val job = picker ?: return true
        picker = null
        if (job !== active) return true
        val files = linkedSetOf<Uri>()
        data?.data?.let { files.add(it) }
        data?.clipData?.let { clip ->
            for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { files.add(it) }
        }
        when {
            result != Activity.RESULT_OK || files.isEmpty() -> { active = null; job.result.success(null) }
            files.size > 30 || files.any { it.scheme != "content" } -> {
                active = null
                job.result.error("picker", "请用系统选择器选择最多 30 个文件", null)
            }
            else -> execute(job, files.toList())
        }
        return true
    }

    private fun execute(job: Job, files: List<Uri>) {
        worker.execute {
            val call = job.call
            val host = call.argument<String>("host")!!
            val expected = call.argument<String>("id")
            val sent = mutableListOf<String>()
            var lastProgress = 0L
            val progress: Progress = { bytes, size ->
                val now = SystemClock.elapsedRealtime()
                if (now - lastProgress > 120 || bytes == size) {
                    lastProgress = now
                    val event = mapOf("bytes" to bytes, "size" to size, "index" to sent.size + 1, "count" to files.size)
                    activity.runOnUiThread { if (job === active) channel.invokeMethod("progress", event) }
                }
            }
            val outcome = runCatching {
                if (call.method != "status" && expected == null) throw TransferFailure("请先配对")
                if (call.method == "put") {
                    for (uri in files) {
                        val (name, size) = metadata(uri)
                        if (size > MAX_FILE) throw TransferFailure("单个文件不能超过 200 MB")
                        resolver.openInputStream(uri)?.use { file ->
                            job.socket.exchange(host, expected) { wire, id ->
                                val request = JSONObject().put("action", "put").put("name", name).put("size", size)
                                    .put("token", secret(id).read())
                                val reply = wire.request(request)
                                if (!reply.optBoolean("ready")) throw TransferFailure("请重新配对")
                                sent.add(wire.upload(file, size, progress))
                            }
                        } ?: throw TransferFailure("无法读取选中的文件")
                    }
                    JSONObject().put("name", sent.first()).put("count", sent.size)
                } else job.socket.exchange(host, expected) { wire, id ->
                    // During discovery look up the credential by the presented certificate,
                    // never by an unauthenticated hostname or LAN address.
                    val key = secret(id)
                    val request = JSONObject().put("action", call.method)
                    if (call.method == "pair") request.put("code", call.argument<String>("code"))
                    else request.put("token", key.read())
                    for (field in listOf("path", "offset", "previous")) request.put(field, call.argument<Any>(field))
                    val reply = wire.request(request)
                    when (call.method) {
                        "status" -> JSONObject().put("id", id)
                            .put("paired", key.configured && reply.optBoolean("paired"))
                        "pair" -> {
                            val token = reply.getString("token")
                            check(token.matches(Regex("[0-9A-F]{64}")))
                            key.save(token)
                            JSONObject().put("paired", true)
                        }
                        "get" -> {
                            if (reply.has("paired")) return@exchange reply
                            val name = reply.getString("name")
                            check(name == call.argument<String>("path")!!.substringAfterLast('/') && !name.contains('\\'))
                            val size = reply.getLong("size")
                            save(name, files.firstOrNull(), wire, size, progress)
                        }
                        else -> reply
                    }
                }
            }
            job.socket.close()
            activity.runOnUiThread {
                if (job !== active) return@runOnUiThread
                active = null
                outcome.fold({ job.result.success(it.toString()) }, { e ->
                    val message = when (e) {
                        is TransferFailure -> e.reason
                        is SocketTimeoutException -> "未连接到文件传输助手，请在电脑打开 LanTouchPad 文件传输并保持解锁"
                        is javax.net.ssl.SSLException -> "无法验证电脑身份，请重新进入传输页核对"
                        is SecurityException -> "无法访问所选文件，请重新选择"
                        is IOException -> "传输中断，请检查连接和存储空间"
                        else -> "传输失败，请检查两端版本并重试"
                    }
                    val prefix = if (sent.isEmpty()) "" else "已发送 " + sent.size + " 个文件。"
                    job.result.error("transfer", prefix + message, null)
                })
            }
        }
    }

    private fun secret(id: String) = EncryptedSecret(activity, "transfer-$id.key", "LanTouchPad.Transfer")

    private fun metadata(uri: Uri): Pair<String, Long> {
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val name = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val size = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (name >= 0 && !cursor.isNull(name)) {
                    return cursor.getString(name) to if (size >= 0 && !cursor.isNull(size)) cursor.getLong(size) else -1L
                }
            }
        }
        throw TransferFailure("无法读取文件名")
    }

    private fun mime(name: String) = MimeTypeMap.getSingleton()
        .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream"

    private fun save(name: String, selected: Uri?, wire: TransferProtocol, size: Long, progress: Progress): JSONObject {
        val modern = Build.VERSION.SDK_INT >= 29
        val uri = if (modern) {
            resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime(name))
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/LanTouchPad")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            })
        } else selected
        if (uri == null) throw TransferFailure("无法创建下载文件")
        try {
            resolver.openOutputStream(uri, "w")?.use { wire.download(it, size, progress) }
                ?: throw TransferFailure("无法写入此文件")
            if (modern) {
                val values = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                if (resolver.update(uri, values, null, null) == 0) throw TransferFailure("无法保存下载文件")
            }
        } catch (e: Exception) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
        val actual = runCatching { metadata(uri).first }.getOrDefault(name)
        return JSONObject().put("name", actual).put("downloads", modern)
    }

    private fun cancel() {
        val job = active ?: return
        active = null
        picker = null
        job.socket.close()
        job.result.success(null)
    }

    fun close() {
        cancel()
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
    }

    private companion object { const val PICK = 7364 }
}
