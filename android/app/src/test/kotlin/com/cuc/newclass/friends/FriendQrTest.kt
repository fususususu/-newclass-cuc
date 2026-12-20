package com.cuc.newclass.friends

import com.google.zxing.RGBLuminanceSource
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.Base64
import java.util.Random
import java.util.zip.DeflaterOutputStream

class FriendQrTest {
    @Test fun compressedQrSurvivesRenderingAndReading() {
        val document = (0..99).joinToString(prefix = "[", postfix = "]") {
            "[$it,1,2,480,580,\"模拟课程\",\"模拟教室\",\"\"]"
        }
        val matrix = requireNotNull(FriendQr.encode(document))
        val pixels = IntArray(matrix.width * matrix.height) { i ->
            if (matrix[i % matrix.width, i / matrix.width]) 0xff000000.toInt() else -1
        }
        val code = FriendQr.scan(RGBLuminanceSource(matrix.width, matrix.height, pixels))
        assertEquals(document, FriendQr.unpack(requireNotNull(code)))
    }

    @Test fun oversizedQrFallsBackToFileInsteadOfTruncating() {
        val bytes = ByteArray(6000)
        Random(42).nextBytes(bytes)
        assertNull(FriendQr.encode(Base64.getEncoder().encodeToString(bytes)))
    }

    @Test fun refusesOtherQrFormatsCorruptionAndOverlongInflatedData() {
        assertThrows(IllegalArgumentException::class.java) { FriendQr.unpack("https://example.invalid/") }
        assertThrows(IllegalArgumentException::class.java) { FriendQr.unpack("NCF1:!") }
        assertThrows(java.io.IOException::class.java) { FriendQr.unpack("NCF1:AAAA") }
        val compressed = ByteArrayOutputStream()
        DeflaterOutputStream(compressed).use { it.write(ByteArray(FriendQr.MAX_BYTES + 1)) }
        val code = "NCF1:" + Base64.getEncoder().encodeToString(compressed.toByteArray())
        assertThrows(IllegalArgumentException::class.java) { FriendQr.unpack(code) }
    }
}
