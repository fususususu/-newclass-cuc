package com.cuc.newclass

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.core.content.FileProvider
import java.io.File
import java.util.UUID
import java.util.zip.ZipFile

internal object TaskAttachments {
    val documents = mapOf(
        "pdf" to "application/pdf",
        "doc" to "application/msword",
        "docx" to "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    )
    private val documentName = Regex(
        """[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\.(pdf|doc|docx)""",
    )
    private const val MAX_BYTES = 20 * 1024 * 1024

    private fun directory(context: Context): File {
        val folder = File(context.filesDir, "task_images")
        check(folder.canonicalFile == folder.absoluteFile)
        check(folder.isDirectory || folder.mkdirs() || folder.isDirectory)
        return folder
    }

    fun copy(context: Context, uri: Uri, document: Boolean? = null): File {
        require(uri.scheme == "content" && !uri.authority.isNullOrBlank())
        require(uri.authority?.substringAfterLast('@') != "${context.packageName}.fileprovider")
        val folder = directory(context)
        val id = UUID.randomUUID().toString()
        val temp = File(folder, "$id.part")
        check(temp.createNewFile())
        try {
            context.contentResolver.openInputStream(uri)!!.use { input ->
                temp.outputStream().buffered().use { output ->
                    val buffer = ByteArray(32 * 1024)
                    var total = 0
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        total += n
                        require(total <= MAX_BYTES)
                        output.write(buffer, 0, n)
                    }
                }
            }
            val extension = documentExtension(temp) ?: imageExtension(temp)
            require(document == null || document == (extension in documents))
            return File(folder, "$id.$extension").also { check(temp.renameTo(it)) }
        } finally {
            temp.delete()
        }
    }

    // Ignore names and MIME types supplied by the sender. Inspect the copy
    // without extracting archives or decoding full-resolution bitmaps.
    internal fun documentExtension(file: File): String? = try {
        detectDocument(file)
    } catch (_: java.io.IOException) {
        null
    }

    private fun detectDocument(file: File): String? {
        val header = ByteArray(8)
        file.inputStream().use { if (it.read(header) != header.size) return null }
        return when {
            header.copyOf(5).contentEquals("%PDF-".toByteArray()) -> "pdf"
            header.contentEquals(byteArrayOf(-48, -49, 17, -32, -95, -79, 26, -31)) -> {
                // Legacy Word files are OLE containers with a WordDocument stream.
                val marker = "WordDocument\u0000".toByteArray(Charsets.UTF_16LE)
                file.inputStream().buffered().use { input ->
                    val entry = ByteArray(128)
                    while (input.read(entry) == entry.size) {
                        if (entry[66] == 2.toByte() && entry.copyOf(marker.size).contentEquals(marker)) return "doc"
                    }
                }
                null
            }
            header.copyOf(4).contentEquals(byteArrayOf(80, 75, 3, 4)) -> ZipFile(file).use { zip ->
                if (zip.getEntry("[Content_Types].xml") != null &&
                    zip.getEntry("word/document.xml") != null &&
                    zip.getEntry("word/vbaProject.bin") == null
                ) "docx" else null
            }
            else -> null
        }
    }

    private fun imageExtension(file: File): String {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        require(bounds.outWidth > 0 && bounds.outHeight > 0 &&
            bounds.outWidth.toLong() * bounds.outHeight <= 64_000_000)
        return when (bounds.outMimeType) {
            "image/jpeg" -> "jpg"
            "image/png" -> "png"
            "image/webp" -> "webp"
            "image/gif" -> "gif"
            "image/heif", "image/heic" -> "heic"
            else -> error("unsupported attachment")
        }
    }

    fun open(activity: Activity, name: String): Boolean = runCatching {
        require(documentName.matches(name))
        val file = File(directory(activity), name)
        require(file.isFile && file.canonicalFile == file.absoluteFile)
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", file)
        activity.startActivity(Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, documents.getValue(file.extension))
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        })
        true
    }.getOrDefault(false)
}
