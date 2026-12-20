package com.cuc.newclass.backup

import com.cuc.newclass.friends.QrCodec
import com.google.zxing.common.BitMatrix
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import java.util.zip.Deflater
import java.util.zip.Inflater
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/** NCS1: Base64(checksum | zlib). NCE1: Base64(salt | IV | GCM(zlib) | tag).
 * Both prefixes identify the version, including the fixed KDF parameters. */
internal object SettingsQr {
    private const val PLAIN = "NCS1:"
    private const val ENCRYPTED = "NCE1:"
    private const val CHECKSUM = 16
    private const val SALT = 16
    private const val IV = 12
    private const val HEADER = SALT + IV
    private const val TAG = 16
    const val MAX_BYTES = 64 * 1024

    // Only a fixed error code may reach Flutter. Parser errors can contain the entire document.
    class Failure(val code: String) : Exception()

    fun checkPrefix(text: String): String {
        if (!text.startsWith(PLAIN) && !text.startsWith(ENCRYPTED)) throw Failure("invalid")
        if (text.length > QrCodec.MAX_TEXT) throw Failure(if (text.startsWith(ENCRYPTED)) "crypto" else "invalid")
        return text
    }

    fun encode(document: String, password: String?): BitMatrix {
        if (document.length > MAX_BYTES) throw Failure("capacity")
        val encrypted = password != null
        val prefix = if (encrypted) ENCRYPTED else PLAIN
        val overhead = if (encrypted) HEADER + TAG else CHECKSUM
        val limit = (QrCodec.MAX_TEXT - prefix.length) / 4 * 3 - overhead
        val raw = document.toByteArray()
        val compressed = ByteArray(limit + 1)
        try {
            if (raw.size > MAX_BYTES) throw Failure("capacity")
            validate(document, encrypted)
            val deflater = Deflater(Deflater.BEST_COMPRESSION)
            val size = try {
                deflater.setInput(raw)
                deflater.finish()
                val count = deflater.deflate(compressed)
                if (count > limit || !deflater.finished()) throw Failure("capacity")
                count
            } finally {
                deflater.end()
            }
            val packet = if (encrypted) {
                val header = ByteArray(HEADER).also { SecureRandom().nextBytes(it) }
                header + crypt(Cipher.ENCRYPT_MODE, password, header, compressed, 0, size)
            } else {
                val payload = compressed.copyOf(size)
                checksum(payload) + payload
            }
            return QrCodec.encode(prefix + Base64.getEncoder().encodeToString(packet))
                ?: throw Failure("capacity")
        } finally {
            raw.fill(0)
            compressed.fill(0)
        }
    }

    fun decode(code: String, password: String?): String {
        val encrypted = checkPrefix(code).startsWith(ENCRYPTED)
        val prefix = if (encrypted) ENCRYPTED else PLAIN
        val compressed = try {
            val encoded = code.substring(prefix.length)
            val packet = Base64.getDecoder().decode(encoded)
            require(Base64.getEncoder().encodeToString(packet) == encoded)
            if (encrypted) {
                require(packet.size > HEADER + TAG)
                crypt(Cipher.DECRYPT_MODE, password, packet.copyOf(HEADER), packet, HEADER, packet.size - HEADER)
            } else {
                require(packet.size > CHECKSUM)
                val payload = packet.copyOfRange(CHECKSUM, packet.size)
                require(MessageDigest.isEqual(packet.copyOf(CHECKSUM), checksum(payload)))
                payload
            }
        } catch (_: Exception) {
            throw Failure(if (encrypted) "crypto" else "invalid")
        }
        val raw = ByteArray(MAX_BYTES + 1)
        val inflater = Inflater()
        try {
            inflater.setInput(compressed)
            var size = 0
            while (!inflater.finished()) {
                val count = inflater.inflate(raw, size, raw.size - size)
                require(count > 0 && size + count <= MAX_BYTES)
                size += count
            }
            require(inflater.remaining == 0)
            val document = raw.decodeToString(endIndex = size, throwOnInvalidSequence = true)
            validate(document, encrypted)
            return document
        } catch (_: Exception) {
            throw Failure("invalid")
        } finally {
            inflater.end()
            raw.fill(0)
            compressed.fill(0)
        }
    }

    private fun checksum(payload: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").run {
        update(PLAIN.toByteArray())
        digest(payload).copyOf(CHECKSUM)
    }

    private fun crypt(
        mode: Int, password: String?, header: ByteArray, input: ByteArray, offset: Int, count: Int,
    ): ByteArray {
        if (password.isNullOrBlank() || password.length !in 8..128) throw Failure("crypto")
        val chars = password.toCharArray()
        val spec = PBEKeySpec(chars, header.copyOf(SALT), 600_000, 256)
        chars.fill('\u0000')
        try {
            val key = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
            try {
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(mode, SecretKeySpec(key, "AES"), GCMParameterSpec(TAG * 8, header, SALT, IV))
                cipher.updateAAD(ENCRYPTED.toByteArray())
                cipher.updateAAD(header)
                return cipher.doFinal(input, offset, count)
            } finally {
                key.fill(0)
            }
        } catch (_: Exception) {
            throw Failure("crypto")
        } finally {
            spec.clearPassword()
        }
    }

    // Dart owns the settings allowlist. Never allow a credentials field in a plain packet,
    // including nested fields and JSON-escaped keys.
    private fun validate(document: String, encrypted: Boolean) {
        val root = try {
            val parser = JSONTokener(document)
            val value = parser.nextValue() as JSONObject
            require(parser.nextClean() == '\u0000')
            value
        } catch (_: Exception) {
            throw Failure("invalid")
        } catch (_: StackOverflowError) {
            throw Failure("invalid")
        }
        if (!encrypted && hasCredentials(root)) throw Failure("invalid")
    }

    private fun hasCredentials(value: Any?, depth: Int = 0): Boolean {
        if (depth > 64) throw Failure("invalid")
        return when (value) {
            is JSONObject -> value.keys().asSequence().any { key ->
                key == "credentials" || hasCredentials(value.opt(key), depth + 1)
            }
            is JSONArray -> (0 until value.length()).any { hasCredentials(value.opt(it), depth + 1) }
            else -> false
        }
    }
}
