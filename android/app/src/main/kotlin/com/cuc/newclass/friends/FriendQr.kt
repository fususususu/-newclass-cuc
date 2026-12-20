package com.cuc.newclass.friends

import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.EncodeHintType
import com.google.zxing.LuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.WriterException
import com.google.zxing.common.BitMatrix
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.util.Base64
import java.util.zip.DeflaterOutputStream
import java.util.zip.InflaterInputStream

/** Shared QR transport only. Each channel validates its own payload. */
internal object QrCodec {
    const val MAX_TEXT = 2953

    fun read(input: InputStream, limit: Int): ByteArray {
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            val n = input.read(buffer)
            if (n < 0) break
            require(n > 0 && output.size() + n <= limit)
            output.write(buffer, 0, n)
        }
        return output.toByteArray()
    }

    fun encode(text: String): BitMatrix? {
        if (text.length > MAX_TEXT) return null
        val level = if (text.length <= 2331) ErrorCorrectionLevel.M else ErrorCorrectionLevel.L
        return try {
            QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 1080, 1080,
                mapOf(EncodeHintType.ERROR_CORRECTION to level, EncodeHintType.MARGIN to 4))
        } catch (_: WriterException) {
            null
        }
    }

    fun scan(source: LuminanceSource): String? = try {
        QRCodeReader().decode(BinaryBitmap(HybridBinarizer(source)),
            mapOf(DecodeHintType.TRY_HARDER to true)).text
    } catch (_: ReaderException) {
        null
    }
}

internal object FriendQr {
    private const val PREFIX = "NCF1:"
    const val MAX_BYTES = 256 * 1024

    fun read(input: InputStream, limit: Int = MAX_BYTES) = QrCodec.read(input, limit)

    fun encode(document: String): BitMatrix? {
        val raw = document.toByteArray()
        require(raw.size in 1..MAX_BYTES)
        val compressed = ByteArrayOutputStream()
        DeflaterOutputStream(compressed).use { it.write(raw) }
        return QrCodec.encode(PREFIX + Base64.getEncoder().encodeToString(compressed.toByteArray()))
    }

    fun scan(source: LuminanceSource): String? = QrCodec.scan(source)

    fun unpack(text: String): String {
        require(text.startsWith(PREFIX) && text.length <= QrCodec.MAX_TEXT)
        val bytes = Base64.getDecoder().decode(text.substring(PREFIX.length))
        return InflaterInputStream(bytes.inputStream()).use { read(it) }
            .decodeToString(throwOnInvalidSequence = true)
    }
}
