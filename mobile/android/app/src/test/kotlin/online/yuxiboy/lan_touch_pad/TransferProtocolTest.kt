package online.yuxiboy.lan_touch_pad

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException

class TransferProtocolTest {
    private fun replies(vararg values: String): ByteArrayInputStream {
        val data = ByteArrayOutputStream()
        val output = DataOutputStream(data)
        for (value in values) {
            val bytes = value.toByteArray()
            output.writeInt(bytes.size)
            output.write(bytes)
        }
        return data.toByteArray().inputStream()
    }

    @Test fun uploadStreamsChunksAndHandlesUnicode() {
        val output = ByteArrayOutputStream()
        val wire = TransferProtocol(replies("""{"ready":true}""", """{"name":"测试 (1).jpg"}"""), output)
        assertTrue(wire.request(JSONObject().put("name", "测试.jpg")).getBoolean("ready"))
        val file = ByteArray(220000) { it.toByte() }
        var count = 0L
        assertEquals("测试 (1).jpg", wire.upload(file.inputStream(), -1) { done, _ -> count = done })
        assertEquals(file.size.toLong(), count)
        val input = DataInputStream(output.toByteArray().inputStream())
        val body = ByteArray(input.readInt())
        input.readFully(body)
        assertEquals("测试.jpg", JSONObject(String(body)).getString("name"))
        val result = ByteArrayOutputStream()
        while (true) {
            val size = input.readInt()
            if (size == 0) break
            assertTrue(size in 1..65536)
            val block = ByteArray(size)
            input.readFully(block)
            result.write(block)
        }
        assertArrayEquals(file, result.toByteArray())
        assertEquals(-1, input.read())
    }

    @Test fun downloadAndEmptyFile() {
        val bytes = ByteArray(130003) { (it * 7).toByte() }
        val wire = TransferProtocol(bytes.inputStream(), ByteArrayOutputStream())
        val file = ByteArrayOutputStream()
        wire.download(file, 0) { _, _ -> fail() }
        wire.download(file, bytes.size.toLong()) { _, _ -> }
        assertArrayEquals(bytes, file.toByteArray())
    }

    @Test(expected = EOFException::class) fun shortDownloadFails() {
        TransferProtocol(byteArrayOf(1).inputStream(), ByteArrayOutputStream())
            .download(ByteArrayOutputStream(), 2) { _, _ -> }
    }

    @Test(expected = TransferFailure::class) fun incorrectUploadSizeDoesNotCommit() {
        TransferProtocol(replies(), ByteArrayOutputStream()).upload(byteArrayOf(1).inputStream(), 2) { _, _ -> }
    }

    @Test(expected = TransferFailure::class) fun rejectHugeResponseBeforeAllocation() {
        TransferProtocol(byteArrayOf(127, 0, 0, 0).inputStream(), ByteArrayOutputStream()).request(JSONObject())
    }

    @Test(expected = TransferFailure::class) fun rejectHugeFile() {
        TransferProtocol(replies(), ByteArrayOutputStream()).download(ByteArrayOutputStream(), MAX_FILE + 1) { _, _ -> }
    }
}
