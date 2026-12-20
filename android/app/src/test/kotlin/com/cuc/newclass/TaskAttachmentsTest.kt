package com.cuc.newclass

import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class TaskAttachmentsTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun detectsContentRatherThanFilename() {
        val file = folder.newFile("report.docx")
        file.writeText("plain text")
        assertNull(TaskAttachments.documentExtension(file))
        file.writeText("%PDF-1.7\n%%EOF")
        assertEquals("pdf", TaskAttachments.documentExtension(file))
        file.writeBytes(byteArrayOf(80, 75, 3, 4, 0, 0, 0, 0))
        assertNull(TaskAttachments.documentExtension(file))
    }

    @Test fun checksLegacyWordStream() {
        val file = folder.newFile("report.doc")
        val ole = ByteArray(1024)
        byteArrayOf(-48, -49, 17, -32, -95, -79, 26, -31).copyInto(ole)
        file.writeBytes(ole)
        assertNull(TaskAttachments.documentExtension(file))
        "WordDocument\u0000".toByteArray(Charsets.UTF_16LE).copyInto(ole, 512)
        ole[512 + 66] = 2
        file.writeBytes(ole)
        assertEquals("doc", TaskAttachments.documentExtension(file))
    }

    @Test fun checksWordPackageEntriesWithoutExtracting() {
        fun archive(vararg entries: String): File = folder.newFile().also { file ->
            ZipOutputStream(file.outputStream()).use { zip ->
                for (name in entries) {
                    zip.putNextEntry(ZipEntry(name))
                    zip.write("<xml/>".toByteArray())
                    zip.closeEntry()
                }
            }
        }
        val types = "[Content_Types].xml"
        val word = "word/document.xml"
        assertNull(TaskAttachments.documentExtension(archive(types, "xl/workbook.xml")))
        assertNull(TaskAttachments.documentExtension(archive(types, word, "word/vbaProject.bin")))
        assertEquals("docx", TaskAttachments.documentExtension(archive(types, word)))
    }
}
