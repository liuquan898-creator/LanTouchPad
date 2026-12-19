package online.yuxiboy.lan_touch_pad

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Each purpose uses a separate Android Keystore alias and private, non-backed-up file. */
internal class EncryptedSecret(context: Context, fileName: String, private val alias: String) {
    private val file = AtomicFile(File(context.noBackupFilesDir, fileName))
    val configured get() = file.baseFile.isFile

    private fun wrappingKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val spec = KeyGenParameterSpec.Builder(
            alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(spec) }.generateKey()
    }

    fun read(): String? {
        if (!configured) return null
        val bytes = file.readFully()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, wrappingKey(), GCMParameterSpec(128, bytes, 0, 12))
        return String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8)
    }

    fun save(key: String?) {
        if (key == null) {
            file.delete()
            check(!configured)
            return
        }
        require(key.length in 1..1024 && key.all { it.code in 33..126 })
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, wrappingKey())
        check(cipher.iv.size == 12)
        val bytes = cipher.iv + cipher.doFinal(key.toByteArray())
        val output = file.startWrite()
        try {
            output.write(bytes)
            file.finishWrite(output)
        } catch (e: Exception) {
            file.failWrite(output)
            throw e
        }
        check(file.readFully().contentEquals(bytes))
    }
}

internal class DoubaoKey(context: Context) {
    private val secret = EncryptedSecret(context, "doubao.key", "LanTouchPad.Doubao")
    val configured get() = secret.configured
    fun save(key: String?) = secret.save(key)
    fun read(): String? = try { secret.read() } catch (_: Exception) { throw DoubaoFailure("doubao_key") }
}
