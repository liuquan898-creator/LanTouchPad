package online.yuxiboy.lan_touch_pad

import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.Closeable
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.ArrayDeque
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

internal interface Dictation : Closeable {
    fun accept(samples: ShortArray, count: Int)
    fun finish(): String
}

internal class DoubaoFailure(val reason: String) : IOException(reason)

/** One WebSocket per hold. Only the recorder thread owns the audio queue and sequence. */
internal class DoubaoStream(
    key: String,
    private val preview: (String) -> Unit,
    sockets: WebSocket.Factory = client,
) : WebSocketListener(), Dictation {
    private companion object {
        val client by lazy {
            OkHttpClient.Builder()
                .followRedirects(false) // never forward the API key to a different host
                .retryOnConnectionFailure(false)
                .connectTimeout(6, TimeUnit.SECONDS)
                .pingInterval(10, TimeUnit.SECONDS)
                .build()
        }
    }

    private val ready = CountDownLatch(1)
    private val done = CountDownLatch(1)
    private val pending = ArrayDeque<ByteArray>()
    private var sequence = 1
    @Volatile private var ending = false
    @Volatile private var failure: DoubaoFailure? = null
    @Volatile private var transcript = ""
    private val socket = sockets.newWebSocket(
        Request.Builder()
            .url("wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_async")
            .header("X-Api-Key", key)
            .header("X-Api-Resource-Id", "volc.seedasr.sauc.duration")
            .header("X-Api-Request-Id", UUID.randomUUID().toString())
            .header("X-Api-Connect-Id", UUID.randomUUID().toString())
            .build(),
        this,
    )

    override fun onOpen(webSocket: WebSocket, response: Response) {
        if (!webSocket.send(DoubaoProtocol.start())) fail("doubao_network")
    }

    override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
        if (done.count == 0L) return
        val reply = try {
            DoubaoProtocol.read(bytes)
        } catch (e: DoubaoFailure) {
            return fail(e.reason)
        } catch (_: Exception) {
            return fail("doubao_protocol")
        }
        ready.countDown()
        // result_type=full includes previous sentences AND corrections to the partial text.
        if (reply.text.isNotBlank() && reply.text != transcript) {
            transcript = reply.text
            preview(transcript.takeLast(80))
        }
        if (reply.last) {
            if (!ending) return fail("doubao_interrupted")
            done.countDown()
            webSocket.close(1000, null)
        }
    }

    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
        fail(when (response?.code) {
            401, 403 -> "doubao_auth"
            402, 429 -> "doubao_quota"
            else -> "doubao_network"
        })
    }

    override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
        fail("doubao_interrupted")
        webSocket.close(1000, null)
    }

    @Synchronized private fun fail(reason: String) {
        if (done.count == 0L) return
        failure = DoubaoFailure(reason)
        ready.countDown()
        done.countDown()
    }

    override fun accept(samples: ShortArray, count: Int) {
        failure?.let { throw it }
        val pcm = ByteBuffer.allocate(count * 2).order(ByteOrder.LITTLE_ENDIAN)
        pcm.asShortBuffer().put(samples, 0, count)
        // Keep speech from the handshake, plus one real audio block for the last packet.
        pending.addLast(pcm.array())
        if (ready.count == 0L) drain()
        if (pending.size > 80) throw DoubaoFailure("doubao_network")
    }

    private fun drain() {
        while (pending.size > 1) send(pending.removeFirst(), last = false)
    }

    private fun send(pcm: ByteArray, last: Boolean) {
        failure?.let { throw it }
        if (socket.queueSize() > 256_000 ||
            !socket.send(DoubaoProtocol.audio(++sequence, pcm, last))) {
            throw DoubaoFailure("doubao_network")
        }
    }

    override fun finish(): String {
        failure?.let { throw it }
        if (pending.isEmpty()) return ""
        if (!ready.await(8, TimeUnit.SECONDS)) throw DoubaoFailure("doubao_network")
        drain()
        ending = true
        send(pending.removeFirst(), last = true)
        if (!done.await(10, TimeUnit.SECONDS)) throw DoubaoFailure("doubao_timeout")
        failure?.let { throw it }
        return transcript
    }

    override fun close() {
        if (done.count != 0L) fail("doubao_interrupted")
        if (failure != null || !ending) socket.cancel()
    }
}

/** Doubao ASR v3. Header and sizes are big-endian, PCM samples are little-endian. */
internal object DoubaoProtocol {
    private const val CONFIG = """{
        "user":{"uid":"lantouchpad"},
        "audio":{"format":"pcm","codec":"raw","rate":16000,"bits":16,"channel":1},
        "request":{"model_name":"bigmodel","result_type":"full","enable_nonstream":true,
                   "enable_itn":true,"enable_punc":true}
    }"""

    fun start() = frame(0x11, 0x11, 1, CONFIG.toByteArray())
    fun audio(seq: Int, pcm: ByteArray, last: Boolean) =
        if (last) frame(0x23, 0x01, -seq, pcm) else frame(0x21, 0x01, seq, pcm)

    private fun frame(typeFlags: Int, encoding: Int, seq: Int, body: ByteArray): ByteString {
        val output = ByteArrayOutputStream()
        GZIPOutputStream(output).use { it.write(body) }
        val payload = output.toByteArray()
        return ByteBuffer.allocate(12 + payload.size)
            .put(0x11).put(typeFlags.toByte()).put(encoding.toByte()).put(0)
            .putInt(seq).putInt(payload.size).put(payload).array().toByteString()
    }

    data class Reply(val text: String, val last: Boolean)

    fun read(message: ByteString): Reply {
        val input = message.asByteBuffer()
        val version = input.get().toInt()
        val kind = input.get().toInt() and 0xff
        val compression = input.get().toInt() and 0xf
        require(version shr 4 == 1 && version and 15 >= 1)
        input.position((version and 15) * 4)
        if (kind shr 4 == 15) {
            throw DoubaoFailure(when (input.int) {
                45000002 -> "doubao_empty"
                45000081 -> "doubao_timeout"
                else -> "doubao_service"
            })
        }
        require(kind shr 4 == 9)
        if (kind and 1 != 0) input.int // optional sequence
        if (kind and 4 != 0) input.int // optional event
        val length = input.int
        require(length == input.remaining() && compression in 0..1)
        val payload = ByteArray(length).also { input.get(it) }
        val data = if (compression == 1) {
            GZIPInputStream(payload.inputStream()).use { it.readBytes() }
        } else payload
        val json = JSONObject(String(data, Charsets.UTF_8))
        val text = when (val result = json.opt("result")) {
            is JSONObject -> result.optString("text", "")
            is JSONArray -> (0 until result.length()).joinToString("") {
                result.optJSONObject(it)?.optString("text", "").orEmpty()
            }
            else -> ""
        }
        return Reply(text, kind and 2 != 0)
    }
}
