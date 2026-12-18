package org.vrpassthroughplayer.plugin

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

/**
 * The viewer's own translation API keys, encrypted with a non-exportable Android
 * Keystore key and kept out of backups. Never logged or written anywhere else.
 * One key is stored as it is; keys for several services as a small JSON map.
 */
internal object TranslationSecret : WrappedSecret("thru3d_translation_v1", "translation-key.bin", 4096)

internal open class WrappedSecret(private val alias: String, private val filename: String, private val limit: Int) {

    private fun wrapper(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        return (store.getEntry(alias, null) as? KeyStore.SecretKeyEntry)?.secretKey ?: KeyGenerator
            .getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
                init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            }.generateKey()
    }

    private fun file(context: Context) = AtomicFile(File(context.noBackupFilesDir, filename))

    @Synchronized fun load(context: Context): String = runCatching {
        val store = file(context)
        if (!store.baseFile.exists() && !File(store.baseFile.path + ".bak").exists()) return ""
        val data = store.readFully()
        require(data.size in 29..(limit + 28))
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, wrapper(), GCMParameterSpec(128, data, 0, 12)) }
        String(cipher.doFinal(data, 12, data.size - 12), Charsets.UTF_8)
    }.getOrDefault("")

    /** An empty [value] removes the stored key. */
    @Synchronized fun save(context: Context, value: String): Boolean = runCatching {
        val store = file(context)
        if (value.isEmpty()) { store.delete(); return true }
        val bytes = value.toByteArray(Charsets.UTF_8)
        require(bytes.size <= limit)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, wrapper()) }
        val output = store.startWrite()
        try { output.write(cipher.iv + cipher.doFinal(bytes)); store.finishWrite(output) }
        catch (error: Exception) { store.failWrite(output); throw error }
        true
    }.getOrDefault(false)
}
