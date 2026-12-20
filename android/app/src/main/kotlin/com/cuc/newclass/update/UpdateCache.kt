package com.cuc.newclass.update

import java.io.File

/** Called under the UpdateJobs lock. Never ask status() to measure cache: it can cancel work. */
internal object UpdateCache {
    const val TTL = 7 * 86400000L
    private val legacy = Regex("newclass-[0-9]+\\.apk")
    private val artifact = Regex("[0-9]+-[0-9]+-[a-f0-9]{64}\\.(part|etag|apk)")

    private fun files(cache: File): List<File> {
        val root = cache.canonicalFile
        val dir = File(root, "updates")
        fun entries(folder: File, pattern: Regex): List<File> {
            if (!folder.exists()) return emptyList()
            check(folder.canonicalFile == folder && folder.isDirectory) { "更新缓存不可用" }
            return checkNotNull(folder.listFiles()) { "更新缓存不可用" }.filter {
                pattern.matches(it.name) && it.isFile && it.canonicalFile == it
            }
        }
        return entries(dir, artifact) + entries(root, legacy)
    }

    private fun delete(file: File) {
        check(file.canonicalFile == file && file.isFile && file.delete()) { "无法删除更新缓存" }
    }

    fun clear(cache: File, keep: String?) {
        files(cache).filter { it.nameWithoutExtension != keep }.forEach(::delete)
    }

    fun inspect(cache: File, active: Boolean, key: String?, updated: Long, now: Long,
        clearExpired: Boolean = false): Map<String, Any> {
        check(!clearExpired || !active) { "请先取消下载" }
        val files = files(cache)
        // Keep a resumable part and its validator together. Installing an older
        // cached APK also renews the job timestamp without touching the file.
        val cutoff = now - TTL
        val expired = files.groupBy { it.nameWithoutExtension }.filter { (id, group) ->
            !active && (id != key || updated in 1L until cutoff) &&
                group.all { it.lastModified() in 1L until cutoff }
        }
        val stale = expired.values.flatten()
        val sizes = mapOf("total" to files.sumOf { it.length() },
            "expired" to stale.sumOf { it.length() }, "active" to active,
            "currentExpired" to (key != null && key in expired))
        if (clearExpired) stale.forEach(::delete)
        return sizes
    }
}
