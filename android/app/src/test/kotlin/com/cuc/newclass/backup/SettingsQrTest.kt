package com.cuc.newclass.backup

import com.cuc.newclass.friends.FriendQr
import com.cuc.newclass.friends.QrCodec
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.BitMatrix
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.security.MessageDigest
import java.util.Base64
import java.util.Random
import java.util.zip.DeflaterOutputStream

class SettingsQrTest {
    private val settings = """{"theme":"夜间","scale":1.1}"""
    private val privateSettings = """{"theme":"夜间","credentials":{"login":"test-marker"}}"""
    private val password = "测试用独立口令-123"

    private fun scan(matrix: BitMatrix): String {
        val pixels = IntArray(matrix.width * matrix.height) { i ->
            if (matrix[i % matrix.width, i / matrix.width]) 0xff000000.toInt() else -1
        }
        return SettingsQr.checkPrefix(requireNotNull(QrCodec.scan(
            RGBLuminanceSource(matrix.width, matrix.height, pixels))))
    }

    private fun fails(code: String, block: () -> Unit) {
        val error = assertThrows(SettingsQr.Failure::class.java) { block() }
        assertEquals(code, error.code)
    }

    private fun mutate(text: String, index: Int): String {
        val bytes = Base64.getDecoder().decode(text.substring(5))
        val position = if (index < 0) bytes.lastIndex else index
        bytes[position] = (bytes[position].toInt() xor 1).toByte()
        return text.take(5) + Base64.getEncoder().encodeToString(bytes)
    }

    private fun plainPacket(raw: ByteArray, extra: ByteArray = byteArrayOf()): String {
        val output = ByteArrayOutputStream()
        DeflaterOutputStream(output).use { it.write(raw) }
        val compressed = output.toByteArray() + extra
        val checksum = MessageDigest.getInstance("SHA-256")
            .digest("NCS1:".toByteArray() + compressed).copyOf(16)
        return "NCS1:" + Base64.getEncoder().encodeToString(checksum + compressed)
    }

    @Test fun plainRoundTripAndProtocolIsolation() {
        val text = scan(SettingsQr.encode(settings, null))
        assertTrue(text.startsWith("NCS1:"))
        assertEquals(settings, SettingsQr.decode(text, null))
        assertThrows(IllegalArgumentException::class.java) { FriendQr.unpack(text) }
        for (bad in listOf("NCF1:AAAA", "NCS2:AAAA", "https://example.invalid/")) {
            fails("invalid") { SettingsQr.checkPrefix(bad) }
            fails("invalid") { SettingsQr.decode(bad, password) }
        }
    }

    @Test fun encryptedRoundTripRandomizesHeaderAndAuthenticatesEveryPart() {
        val text = scan(SettingsQr.encode(privateSettings, password))
        assertTrue(text.startsWith("NCE1:"))
        assertFalse(text.contains("test-marker"))
        val another = scan(SettingsQr.encode(privateSettings, password))
        val first = Base64.getDecoder().decode(text.substring(5))
        val second = Base64.getDecoder().decode(another.substring(5))
        assertFalse(first.copyOf(16).contentEquals(second.copyOf(16)))
        assertFalse(first.copyOfRange(16, 28).contentEquals(second.copyOfRange(16, 28)))
        assertEquals(privateSettings, SettingsQr.decode(text, password))
        fails("crypto") { SettingsQr.decode(text, null) }
        fails("crypto") { SettingsQr.decode(text, "wrong-password") }
        for (position in listOf(0, 16, 28, -1)) {
            fails("crypto") { SettingsQr.decode(mutate(text, position), password) }
        }
        fails("crypto") { SettingsQr.decode(text.dropLast(4), password) }
        fails("crypto") { SettingsQr.decode("NCE1:!", password) }
        fails("invalid") { SettingsQr.decode(text.replaceFirst("NCE1:", "NCS1:"), password) }
    }

    @Test fun rejectsUnprotectedCredentialsEvenWithEscapesOrForgedChecksum() {
        for (document in listOf(privateSettings, """{"nested":[{"credent\u0069als":null}]}""")) {
            fails("invalid") { SettingsQr.encode(document, null) }
            fails("invalid") { SettingsQr.decode(plainPacket(document.toByteArray()), password) }
        }
        fails("crypto") { SettingsQr.encode(privateSettings, "        ") }
        fails("crypto") { SettingsQr.encode(privateSettings, "short") }
    }

    @Test fun rejectsPlainCorruptionTrailingCompressedDataAndInvalidDocuments() {
        val text = scan(SettingsQr.encode(settings, null))
        for (bad in listOf(mutate(text, 0), mutate(text, -1), text.dropLast(1), "NCS1:!",
            plainPacket(settings.toByteArray(), byteArrayOf(0)), plainPacket(byteArrayOf(-1)),
            plainPacket("[]".toByteArray()), plainPacket("{}{}".toByteArray()))) {
            fails("invalid") { SettingsQr.decode(bad, null) }
        }
    }

    @Test fun boundsBothRawAndCompressedSizesWithoutTruncation() {
        val document = "{\"x\":\"" + "a".repeat(SettingsQr.MAX_BYTES - 8) + "\"}"
        assertEquals(document, SettingsQr.decode(scan(SettingsQr.encode(document, null)), null))
        fails("capacity") { SettingsQr.encode(document + " ", null) }
        fails("invalid") { SettingsQr.decode(plainPacket((document + " ").toByteArray()), null) }
        val bytes = ByteArray(4000).also { Random(42).nextBytes(it) }
        val bulky = """{"value":"${Base64.getEncoder().encodeToString(bytes)}"}"""
        fails("capacity") { SettingsQr.encode(bulky, null) }
        fails("capacity") { SettingsQr.encode(bulky, password) }
        fails("invalid") { SettingsQr.decode("NCS1:" + "A".repeat(2950), null) }
    }
}
