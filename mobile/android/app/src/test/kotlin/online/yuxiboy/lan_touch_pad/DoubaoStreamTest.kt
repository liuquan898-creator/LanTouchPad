package online.yuxiboy.lan_touch_pad

import okhttp3.OkHttpClient
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

class DoubaoStreamTest {
    private fun reply(text: String, last: Boolean = false): ByteString {
        val json = """{"result":{"text":"$text"}}"""
        val output = ByteArrayOutputStream()
        GZIPOutputStream(output).use { it.write(json.toByteArray()) }
        return ByteBuffer.allocate(12 + output.size())
            .put(0x11).put(if (last) 0x93.toByte() else 0x91.toByte()).put(0x11).put(0)
            .putInt(if (last) -3 else 1).putInt(output.size())
            .put(output.toByteArray()).array().toByteString()
    }

    private fun unpack(packet: ByteString, header: Int, sequence: Int): ByteArray {
        val buffer = packet.asByteBuffer()
        assertEquals(header, buffer.int)
        assertEquals(sequence, buffer.int)
        val size = buffer.int
        assertEquals(buffer.remaining(), size)
        val compressed = ByteArray(size).also { buffer.get(it) }
        return GZIPInputStream(compressed.inputStream()).use { it.readBytes() }
    }

    private fun localClient(server: MockWebServer): OkHttpClient =
        OkHttpClient.Builder().addInterceptor { chain ->
            val req = chain.request()
            check(req.url.toString() == "https://openspeech.bytedance.com/api/v3/sauc/bigmodel_async")
            chain.proceed(req.newBuilder().url(server.url("/")).build())
        }.build()

    @Test fun streamsBufferedPcmAndUsesFinalCorrectionOnlyOnce() {
        MockWebServer().use { server ->
            val packets = LinkedBlockingQueue<ByteString>()
            val previews = LinkedBlockingQueue<String>()
            val firstAudio = CountDownLatch(1)
            val allowAck = CountDownLatch(1)
            server.enqueue(MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                    packets.add(bytes)
                    when (bytes[1].toInt()) {
                        0x11 -> {
                            allowAck.await(2, TimeUnit.SECONDS)
                            webSocket.send(reply(""))
                        }
                        0x21 -> {
                            webSocket.send(reply("第一具"))
                            firstAudio.countDown()
                        }
                        0x23 -> webSocket.send(reply("第一句。第二句。", last = true))
                    }
                }

                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                    webSocket.close(code, null)
                }
            }))
            server.start()
            DoubaoStream("test-only", { previews.add(it) }, localClient(server)).use { stream ->
                stream.accept(shortArrayOf(0x1234, -2, 0), 2)
                allowAck.countDown()
                val request = server.takeRequest(3, TimeUnit.SECONDS)!!
                assertEquals("test-only", request.getHeader("X-Api-Key"))
                assertEquals("volc.seedasr.sauc.duration", request.getHeader("X-Api-Resource-Id"))
                assertNotNull(request.getHeader("X-Api-Request-Id"))
                val config = JSONObject(String(unpack(packets.poll(3, TimeUnit.SECONDS)!!, 0x11111100, 1)))
                assertTrue(config.getJSONObject("request").getBoolean("enable_nonstream"))
                assertEquals("full", config.getJSONObject("request").getString("result_type"))
                assertEquals(16000, config.getJSONObject("audio").getInt("rate"))
                // Hold through silence, including the initial handshake.
                var count = 1
                while (count < 30 && firstAudio.count != 0L) {
                    stream.accept(shortArrayOf(0), 1)
                    count++
                    firstAudio.await(50, TimeUnit.MILLISECONDS)
                }
                assertEquals("第一具", previews.poll(2, TimeUnit.SECONDS))
                assertArrayEquals(byteArrayOf(0x34, 0x12, -2, -1), unpack(packets.poll(2, TimeUnit.SECONDS)!!, 0x11210100, 2))
                stream.accept(shortArrayOf(9), 1)
                assertEquals("第一句。第二句。", stream.finish())
                repeat(count - 1) {
                    assertArrayEquals(byteArrayOf(0, 0), unpack(packets.poll(2, TimeUnit.SECONDS)!!, 0x11210100, it + 3))
                }
                assertArrayEquals(byteArrayOf(9, 0), unpack(packets.poll(2, TimeUnit.SECONDS)!!, 0x11230100, -(count + 2)))
                assertTrue(packets.isEmpty())
            }
        }
    }

    @Test fun recognizesFinalFlagWithoutSequenceAndListResult() {
        val json = """{"result":[{"text":"你好"},{"text":"。"}]}""".toByteArray()
        val packet = ByteBuffer.allocate(8 + json.size)
            .putInt(0x11921000).putInt(json.size).put(json).array().toByteString()
        assertEquals(DoubaoProtocol.Reply("你好。", true), DoubaoProtocol.read(packet))
    }

    @Test fun rejectsBrokenPayloadAndReportsTimeout() {
        assertThrows(IllegalArgumentException::class.java) {
            DoubaoProtocol.read(reply("partial").substring(0, 14))
        }
        val packet = ByteBuffer.allocate(12)
            .putInt(0x11f01000).putInt(45000081).putInt(0).array().toByteString()
        val error = assertThrows(DoubaoFailure::class.java) { DoubaoProtocol.read(packet) }
        assertEquals("doubao_timeout", error.reason)
    }

    @Test fun failedAuthenticationDoesNotSendAudio() {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().setResponseCode(403))
            server.start()
            DoubaoStream("test-only", { fail() }, localClient(server)).use { stream ->
                val error = assertThrows(DoubaoFailure::class.java) {
                    stream.accept(shortArrayOf(7), 1)
                    stream.finish()
                }
                assertEquals("doubao_auth", error.reason)
                assertEquals(1, server.requestCount)
            }
        }
    }

    @Test fun cancelDoesNotFlushPendingSpeech() {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().withWebSocketUpgrade(object : WebSocketListener() {}))
            server.start()
            val stream = DoubaoStream("test-only", { fail() }, localClient(server))
            stream.accept(shortArrayOf(9), 1)
            stream.close()
            val error = assertThrows(DoubaoFailure::class.java) { stream.finish() }
            assertEquals("doubao_interrupted", error.reason)
        }
    }

    @Test fun brokenConnectionCannotCommitAPartialResult() {
        MockWebServer().use { server ->
            server.enqueue(MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                    if (bytes[1].toInt() == 0x11) {
                        webSocket.send(reply(""))
                    } else {
                        webSocket.send(reply("临时文字"))
                        webSocket.close(1001, null)
                    }
                }
            }))
            server.start()
            DoubaoStream("test-only", {}, localClient(server)).use { stream ->
                stream.accept(shortArrayOf(1, 2), 2)
                val error = assertThrows(DoubaoFailure::class.java) { stream.finish() }
                assertEquals("doubao_interrupted", error.reason)
            }
        }
    }
}
