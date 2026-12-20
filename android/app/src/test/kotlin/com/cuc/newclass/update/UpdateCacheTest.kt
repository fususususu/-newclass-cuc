package com.cuc.newclass.update

import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class UpdateCacheTest {
    @get:Rule val folder = TemporaryFolder(File("../../build").canonicalFile)
    private val now = 1800000000000L
    private val old = now - UpdateCache.TTL - 10000
    private val key = "35-16-${"a".repeat(64)}"
    private val dir get() = File(folder.root, "updates").apply { mkdirs() }
    private fun put(name: String, stamp: Long = old, parent: File = dir) = File(parent, name).apply {
        writeText("data")
        check(setLastModified(stamp))
    }

    @Test fun onlyExpiredRecognizedFilesAreRemoved() {
        val apk = put("$key.apk")
        val legacy = put("newclass-26.apk", parent = folder.root)
        val fresh = put("newclass-36.apk", now, folder.root)
        val unknown = put("personal.apk")
        val attachment = put("assignment.part")
        val background = put("background123.part", parent = folder.root)
        val nested = File(dir, "$key.part").apply { mkdir() }
        val info = UpdateCache.inspect(folder.root, false, key, old, now)
        assertEquals(12L, info["total"])
        assertEquals(8L, info["expired"])
        assertTrue(apk.exists() && legacy.exists())
        val cleared = UpdateCache.inspect(folder.root, false, key, old, now, true)
        assertEquals(true, cleared["currentExpired"])
        assertFalse(apk.exists() || legacy.exists())
        assertTrue(listOf(fresh, unknown, attachment, background, nested).all { it.exists() })
    }

    @Test fun renewedInstallationAndRecentPartialKeepTheWholeGroup() {
        val part = put("$key.part")
        val tag = put("$key.etag")
        assertEquals(0L, UpdateCache.inspect(folder.root, false, key, now, now, true)["expired"])
        check(part.setLastModified(now))
        assertEquals(0L, UpdateCache.inspect(folder.root, false, null, 0, now, true)["expired"])
        assertTrue(part.exists() && tag.exists())
    }

    @Test fun activeJobBlocksEvenExpiredArtifactsAfterPreview() {
        val part = put("$key.part")
        assertEquals(4L, UpdateCache.inspect(folder.root, false, key, old, now)["expired"])
        assertEquals(0L, UpdateCache.inspect(folder.root, true, key, old, now)["expired"])
        assertThrows(IllegalStateException::class.java) {
            UpdateCache.inspect(folder.root, true, key, old, now, true)
        }
        assertTrue(part.exists())
    }
}
