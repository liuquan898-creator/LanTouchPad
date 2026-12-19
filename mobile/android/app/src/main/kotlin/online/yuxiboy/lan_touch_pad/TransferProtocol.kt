package online.yuxiboy.lan_touch_pad

import org.json.JSONObject
import java.io.Closeable
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509TrustManager

internal class TransferFailure(val reason: String) : Exception(reason)
internal const val MAX_FILE = 200L * 1024 * 1024
internal typealias Progress = (Long, Long) -> Unit

internal class TransferProtocol(input: InputStream, output: OutputStream) {
    private val source = DataInputStream(input.buffered(65536))
    private val sink = DataOutputStream(output.buffered(65536))

    fun request(message: JSONObject): JSONObject {
        val body = message.toString().toByteArray()
        if (body.size > 16384) throw TransferFailure("文件路径过长")
        sink.writeInt(body.size)
        sink.write(body)
        sink.flush()
        return response()
    }

    private fun response(): JSONObject {
        val size = source.readInt()
        if (size !in 2..1048576) throw TransferFailure("电脑返回了无效数据")
        val bytes = ByteArray(size)
        source.readFully(bytes)
        val reply = JSONObject(String(bytes, Charsets.UTF_8))
        if (reply.has("error")) throw TransferFailure(reply.getString("error"))
        return reply
    }

    fun upload(file: InputStream, size: Long, progress: Progress): String {
        val block = ByteArray(65536)
        var total = 0L
        while (true) {
            val length = file.read(block)
            if (length == -1) break
            if (length == 0) continue
            total += length
            if (total > MAX_FILE) throw TransferFailure("单个文件不能超过 200 MB")
            sink.writeInt(length)
            sink.write(block, 0, length)
            progress(total, size)
        }
        if (size >= 0 && total != size) throw TransferFailure("文件内容发生变化，请重新选择")
        sink.writeInt(0)
        sink.flush()
        return response().getString("name")
    }

    fun download(file: OutputStream, size: Long, progress: Progress) {
        if (size !in 0..MAX_FILE) throw TransferFailure("单个文件不能超过 200 MB")
        val block = ByteArray(65536)
        var total = 0L
        while (total < size) {
            val count = minOf(size - total, block.size.toLong()).toInt()
            source.readFully(block, 0, count)
            file.write(block, 0, count)
            total += count
            progress(total, size)
        }
        file.flush()
    }
}

internal fun fingerprint(cert: X509Certificate): String =
    MessageDigest.getInstance("SHA-256").digest(cert.encoded).joinToString("") { "%02X".format(it) }

// Windows dials the active controller. TLS roles are independent of TCP direction:
// Windows presents its certificate and Android pins it before sending credentials.
internal class TransferSocket : Closeable {
    @Volatile private var cancelled = false
    @Volatile private var listener: ServerSocket? = null
    @Volatile private var current: Socket? = null

    fun <T> exchange(host: String, expected: String?, run: (TransferProtocol, String) -> T): T {
        check(!cancelled)
        val peer = ServerSocket().use { server ->
            listener = server
            check(!cancelled)
            server.reuseAddress = true
            server.bind(InetSocketAddress(45833), 1)
            server.soTimeout = 9000
            val socket = server.accept()
            current = socket
            if (socket.inetAddress.hostAddress != host || cancelled) {
                socket.close()
                throw TransferFailure("连接来源与当前电脑不一致")
            }
            socket
        }
        return peer.use {
            it.soTimeout = 25000
            it.tcpNoDelay = true
            val trust = object : X509TrustManager {
                override fun getAcceptedIssuers() = emptyArray<X509Certificate>()
                override fun checkClientTrusted(chain: Array<X509Certificate>, auth: String) =
                    throw CertificateException()
                override fun checkServerTrusted(chain: Array<X509Certificate>, auth: String) {
                    val cert = chain.singleOrNull() ?: throw CertificateException()
                    cert.checkValidity()
                    if (expected != null && fingerprint(cert) != expected) throw CertificateException()
                }
            }
            val context = SSLContext.getInstance("TLS").apply { init(null, arrayOf(trust), null) }
            (context.socketFactory.createSocket(it, host, 45833, true) as SSLSocket).use { tls ->
                tls.useClientMode = true
                tls.enabledProtocols = tls.supportedProtocols.filter { p -> p == "TLSv1.2" || p == "TLSv1.3" }.toTypedArray()
                tls.startHandshake()
                val id = fingerprint(tls.session.peerCertificates.single() as X509Certificate)
                if (expected != null && id != expected) throw TransferFailure("电脑标识已改变，请重新配对")
                run(TransferProtocol(tls.inputStream, tls.outputStream), id)
            }
        }
    }

    override fun close() {
        cancelled = true
        runCatching { listener?.close() }
        runCatching { current?.close() }
    }
}
