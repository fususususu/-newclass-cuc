package com.cuc.newclass.update

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

internal data class UpdatePackage(
    val code: Long, val name: String, val size: Long, val sha: String, val route: String,
) {
    init {
        require(code in 1..Int.MAX_VALUE && name.isNotBlank() && name.length <= 100)
        require(size in 4..1073741824L && sha.matches(Regex("[0-9a-f]{64}")))
        require(name.matches(Regex("[0-9]+[.][0-9]+[.][0-9]+")))
        require(route.isEmpty() || route in HOSTS)
    }

    val hosts get() = if (route.isEmpty()) HOSTS else listOf(route)
    val key get() = "$code-$size-$sha"

    companion object {
        val HOSTS = listOf("github.com", "v4.gh-proxy.org", "gh-proxy.org", "v6.gh-proxy.org", "cdn.gh-proxy.org")
    }
}

internal data class ApkIdentity(val id: String, val code: Long, val name: String?, val signers: Set<String>)

internal enum class ArchiveError(val message: String) {
    PATH("更新缓存路径异常，请清理更新缓存后重试"),
    SIZE("安装包缺失或大小不符，请重新下载"),
    DIGEST("安装包内容校验失败，请重新下载"),
    PARSE("系统无法解析安装包，请从 GitHub 下载后用系统安装器打开"),
    PACKAGE("安装包的应用包名不匹配，已停止安装"),
    VERSION("安装包版本与更新信息不符，请重新检查更新"),
    NOT_NEWER("已安装相同或更高版本，无需更新"),
    SIGNERS_UNAVAILABLE("系统无法读取应用签名，请从 GitHub 下载后用系统安装器打开"),
    SIGNERS_DIFFER("安装包与当前应用的签名不同，已停止安装。请核对来源，勿卸载原应用"),
}

internal fun UpdatePackage.identityError(current: ApkIdentity, candidate: ApkIdentity?): ArchiveError? = when {
    candidate == null -> ArchiveError.PARSE
    current.id != candidate.id -> ArchiveError.PACKAGE
    // A version error must not conceal a confirmed signer conflict from the fallback UI.
    current.signers.isNotEmpty() && candidate.signers.isNotEmpty() &&
        current.signers != candidate.signers -> ArchiveError.SIGNERS_DIFFER
    candidate.code != code || candidate.name != name -> ArchiveError.VERSION
    code <= current.code -> ArchiveError.NOT_NEWER
    current.signers.isEmpty() || candidate.signers.isEmpty() -> ArchiveError.SIGNERS_UNAVAILABLE
    else -> null
}

internal fun UpdatePackage.fileError(directory: File, file: File): ArchiveError? {
    // A device can alias the app cache. Resolve the parent, never the expected leaf.
    val expected = File(directory.canonicalFile, "$key.apk")
    return when {
        file.name != expected.name || file.canonicalFile != expected -> ArchiveError.PATH
        !file.isFile || file.length() != size -> ArchiveError.SIZE
        else -> null
    }
}

internal fun UpdatePackage.matches(file: File, check: () -> Unit = {}): Boolean {
    if (!file.isFile || file.length() != size) return false
    val digest = MessageDigest.getInstance("SHA-256")
    file.inputStream().use { input ->
        val buffer = ByteArray(65536)
        while (true) {
            check()
            val length = input.read(buffer)
            if (length < 0) break
            digest.update(buffer, 0, length)
        }
    }
    return digest.digest().joinToString("") { "%02x".format(it) } == sha
}

/** Files are private to one (versionCode, length, SHA-256) tuple. A strong
 * validator also protects resumes against a replacement at the mutable latest URL. */
internal class UpdateTransfer(
    private val spec: UpdatePackage,
    directory: File,
    private val check: () -> Unit,
    private val progress: (String, Long, Boolean) -> Unit,
    private val connect: (URL) -> HttpURLConnection = { it.openConnection() as HttpURLConnection },
) {
    private val part = File(directory, "${spec.key}.part")
    private val validator = File(directory, "${spec.key}.etag")
    val apk = File(directory, "${spec.key}.apk")
    @Volatile private var connection: HttpURLConnection? = null

    fun stop() = connection?.disconnect()

    private fun reset() {
        if (part.exists() && !part.delete()) throw IOException("无法重置下载")
        validator.delete()
    }

    fun download(): File {
        if (apk.exists()) {
            if (spec.matches(apk, check)) return apk
            apk.delete()
        }
        var failure: IOException? = null
        for (host in spec.hosts) {
            check()
            try {
                if (part.length() > spec.size) reset()
                if (part.length() == spec.size && finish(host)) return apk
                progress(host, part.length(), false)
                // At most one fresh GET per host after an unsatisfiable/stale range.
                if (!request(host)) {
                    if (part.length() == spec.size && finish(host)) return apk
                    reset()
                    if (!request(host)) throw IOException("分段范围无效")
                }
                if (part.length() != spec.size) throw IOException("下载中断，已保留进度")
                if (!finish(host)) throw IOException("安装包校验失败")
                return apk
            } catch (error: IOException) {
                check()
                failure = error
            }
        }
        throw failure ?: IOException("无法连接更新线路")
    }

    private fun finish(host: String): Boolean {
        progress(host, spec.size, true)
        if (!spec.matches(part, check)) {
            reset()
            return false
        }
        check()
        if (!part.renameTo(apk)) throw IOException("无法保存安装包")
        validator.delete()
        return true
    }

    private fun request(host: String, redirected: URL? = null): Boolean {
        check()
        val offset = part.length()
        val oldTag = validator.takeIf { it.isFile }?.readText()?.takeIf { strongTag(it) }
        val source = "https://github.com/fususususu/-newclass-cuc/releases/download/v${spec.name}/newclass.apk"
        val url = redirected ?: URL(if (host == "github.com") source else "https://$host/$source")
        val http = connect(url)
        connection = http
        try {
            http.instanceFollowRedirects = false
            http.useCaches = false
            http.connectTimeout = 12000
            http.readTimeout = 20000
            http.setRequestProperty("Accept-Encoding", "identity")
            if (offset > 0) {
                http.setRequestProperty("Range", "bytes=$offset-")
                if (oldTag != null) http.setRequestProperty("If-Range", oldTag)
            }
            check()
            val status = http.responseCode
            if (host == "github.com" && redirected == null && status in listOf(301,302,303,307,308)) {
                val next = URL(http.getHeaderField("Location") ?: throw IOException("缺少下载地址"))
                if (next.protocol != "https" || next.host != "release-assets.githubusercontent.com" ||
                    next.userInfo != null || next.port !in listOf(-1,443)) throw IOException("下载地址异常")
                http.disconnect()
                return request(host, next)
            }
            if (status == 416) return false
            if (status != 200 && status != 206) throw IOException("HTTP $status ($host, ${http.getHeaderField("X-GitHub-Request-Id") ?: "-"})")
            val type = http.contentType?.substringBefore(';')?.trim()?.lowercase()
            if (type?.startsWith("text/") == true || type?.contains("json") == true ||
                type?.contains("xml") == true || !http.contentEncoding.orEmpty().lowercase().let { it == "" || it == "identity" }) {
                throw IOException("无效的安装包响应")
            }
            val tag = http.getHeaderField("ETag")?.takeIf { strongTag(it) }
            val start = if (status == 206) offset else 0L
            val range = http.getHeaderField("Content-Range")
            val length = if (status == 206) {
                val fields = range?.let { RANGE.matchEntire(it)?.groupValues }
                val end = fields?.get(2)?.toLongOrNull()
                if (fields == null || fields[1].toLongOrNull() != start || end == null ||
                    end !in start until spec.size || fields[3].toLongOrNull() != spec.size) {
                    throw IOException("服务器返回的分段与版本不匹配")
                }
                if (start > 0 && oldTag != null && oldTag != tag) return false
                end - start + 1
            } else {
                if (range != null) throw IOException("完整响应含分段信息")
                spec.size
            }
            if (http.contentLengthLong >= 0 && http.contentLengthLong != length) throw IOException("响应长度异常")
            http.inputStream.buffered().use { input ->
                if (start == 0L) {
                    input.mark(4)
                    if (!MAGIC.all { input.read() == it }) throw IOException("安装包格式异常")
                    input.reset()
                    check()
                    reset()
                    if (tag != null) validator.writeText(tag)
                }
                copy(input, host, start, length)
            }
            return true
        } finally {
            http.disconnect()
            connection = null
        }
    }

    private fun copy(input: InputStream, host: String, start: Long, length: Long) {
        var count = 0L
        part.outputStreamFor(start).use { output ->
            val buffer = ByteArray(65536)
            while (true) {
                check()
                val n = input.read(buffer)
                if (n < 0) break
                check()
                if (count + n > length) throw IOException("分段超出范围")
                output.write(buffer, 0, n)
                count += n
                progress(host, start + count, false)
            }
        }
        if (count != length) throw IOException("下载中断，已保留进度")
    }

    private fun File.outputStreamFor(offset: Long): java.io.FileOutputStream {
        if (length() != offset) throw IOException("本地分段已变化")
        return java.io.FileOutputStream(this, offset > 0)
    }

    private companion object {
        val MAGIC = intArrayOf(80, 75, 3, 4)
        val RANGE = Regex("bytes ([0-9]+)-([0-9]+)/([0-9]+)", RegexOption.IGNORE_CASE)
        fun strongTag(tag: String) = tag.length in 2..256 && tag.first() == '"' && tag.last() == '"' &&
            tag.all { it.code in 33..126 }
    }
}
