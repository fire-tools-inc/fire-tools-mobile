package dev.mbconsulting.firetools.update

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection
import org.json.JSONException
import org.json.JSONObject

internal const val REPOSITORY = "fire-tools-inc/fire-tools-mobile"
private const val DOWNLOADS = "https://github.com/$REPOSITORY/releases/download"
private const val CHECKSUMS = "SHA256SUMS"
private const val MAX_APK_BYTES = 400L * 1024 * 1024
private const val MAX_TEXT_BYTES = 1024 * 1024

private val VERSION = Regex("""\d{1,4}\.\d{1,4}\.(\d{1,9})""")
private val APK_NAME = Regex("""fire-tools-mobile-v(\d+\.\d+\.\d+)\.apk""")
private val SHA256 = Regex("[0-9a-f]{64}")

/** What the user is told; the exception message is for the log. */
internal enum class Problem { NETWORK, RELEASE, VERIFICATION, STORAGE, INSTALL }

internal class UpdateException(val problem: Problem, message: String, cause: Throwable? = null) :
    IOException(message, cause)

/** The Android version code of a release: one more than the last number, as in scripts/release-version.sh. */
internal fun versionCodeOf(version: String): Long? =
    VERSION.matchEntire(version)?.groupValues?.get(1)?.toLong()?.plus(1)

internal fun apkName(version: String) = "fire-tools-mobile-v$version.apk"

internal fun versionOfApk(name: String): String? = APK_NAME.matchEntire(name)?.groupValues?.get(1)

internal fun sha256(file: File): String {
    val digest = MessageDigest.getInstance("SHA-256")
    file.inputStream().use { input ->
        val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
        while (true) {
            val read = input.read(buffer)
            if (read < 0) break
            digest.update(buffer, 0, read)
        }
    }
    return digest.digest().hex()
}

internal fun ByteArray.hex() = joinToString("") { "%02x".format(it) }

/** The checksum of [name] in a `sha256sum` listing. */
internal fun checksumIn(listing: String, name: String): String? = listing.lineSequence()
    .map { it.trim().split(Regex("""\s+\*?"""), limit = 2) }
    .firstOrNull { it.size == 2 && it[1] == name }
    ?.first()?.lowercase()?.takeIf(SHA256::matches)

internal class Release(val version: String, val versionCode: Long, val size: Long, val digest: String?, val hasChecksums: Boolean) {
    // Names and addresses are built from the checked version, never taken from the answer.
    val fileName get() = apkName(version)
    val apkUrl get() = "$DOWNLOADS/v$version/$fileName"
    val checksumsUrl get() = "$DOWNLOADS/v$version/$CHECKSUMS"
}

internal fun parseRelease(json: String): Release {
    try {
        val body = JSONObject(json)
        val tag = body.getString("tag_name")
        val version = tag.removePrefix("v")
        val code = versionCodeOf(version) ?: throw UpdateException(Problem.RELEASE, "The latest release has an unknown tag: $tag")
        val assets = body.getJSONArray("assets").let { list -> (0 until list.length()).map(list::getJSONObject) }
        val apk = assets.firstOrNull { it.getString("name") == apkName(version) }
        return Release(
            version = version,
            versionCode = code,
            size = apk?.getLong("size") ?: 0,
            digest = apk?.optString("digest")?.removePrefix("sha256:")?.lowercase()?.takeIf(SHA256::matches),
            hasChecksums = assets.any { it.getString("name") == CHECKSUMS },
        )
    } catch (e: JSONException) {
        throw UpdateException(Problem.RELEASE, "GitHub's answer about the latest release could not be read", e)
    }
}

internal class Reply(val status: Int, val body: InputStream, private val disconnect: () -> Unit = {}) : AutoCloseable {
    override fun close() {
        body.close()
        disconnect()
    }
}

internal fun interface Http {
    fun get(url: String): Reply
}

/** HTTPS only. A redirect to plain HTTP is not followed, so it ends as a refused 3xx answer. */
internal object HttpsClient : Http {
    override fun get(url: String): Reply {
        val connection = URL(url).openConnection() as? HttpsURLConnection ?: throw IOException("Not an HTTPS address")
        try {
            connection.connectTimeout = 15_000
            connection.readTimeout = 30_000
            // The default one names the phone model.
            connection.setRequestProperty("User-Agent", "fire-tools-mobile")
            connection.setRequestProperty("Accept", "application/vnd.github+json, application/octet-stream")
            val status = connection.responseCode
            val body = if (status == HttpURLConnection.HTTP_OK) connection.inputStream else ByteArray(0).inputStream()
            return Reply(status, body, connection::disconnect)
        } catch (e: IOException) {
            connection.disconnect()
            throw e
        }
    }
}

/** The GitHub releases of this app: the only address outside the user's own computers the app connects to. */
internal class ReleaseFeed(private val http: Http = HttpsClient) {
    fun latest(): Release = parseRelease(text("https://api.github.com/repos/$REPOSITORY/releases/latest"))

    /** The SHA-256 the APK must have, from every source the release offers. They have to agree. */
    fun checksum(release: Release): String {
        if (release.size !in 1..MAX_APK_BYTES) {
            throw UpdateException(Problem.RELEASE, "${release.version} has no usable ${release.fileName} (${release.size} bytes)")
        }
        val listed = if (release.hasChecksums) {
            checksumIn(text(release.checksumsUrl), release.fileName)
                ?: throw UpdateException(Problem.RELEASE, "$CHECKSUMS of ${release.version} does not list ${release.fileName}")
        } else {
            null
        }
        if (listed != null && release.digest != null && listed != release.digest) {
            throw UpdateException(Problem.RELEASE, "$CHECKSUMS of ${release.version} and GitHub's digest differ")
        }
        return listed ?: release.digest ?: throw UpdateException(Problem.RELEASE, "${release.version} has no SHA-256")
    }

    /** Saves the APK as [target], or throws and leaves nothing behind when its size or [sha256] is wrong. */
    fun download(release: Release, sha256: String, target: File, stopped: () -> Boolean, onProgress: (Long) -> Unit) {
        val partial = File(target.path + ".part")
        val digest = MessageDigest.getInstance("SHA-256")
        var done = 0L
        try {
            open(release.apkUrl).use { reply ->
                partial.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        if (stopped()) throw InterruptedIOException("The download of ${release.version} was stopped")
                        val read = reply.body.read(buffer)
                        if (read < 0) break
                        done += read
                        if (done > release.size) break
                        digest.update(buffer, 0, read)
                        output.write(buffer, 0, read)
                        onProgress(done)
                    }
                }
            }
            if (done < release.size) throw IOException("The download of ${release.version} ended early: $done of ${release.size} bytes")
            if (done > release.size) throw UpdateException(Problem.VERIFICATION, "The download of ${release.version} is larger than announced")
            val actual = digest.digest().hex()
            if (actual != sha256) throw UpdateException(Problem.VERIFICATION, "The download of ${release.version} has SHA-256 $actual instead of $sha256")
            if (!partial.renameTo(target)) throw UpdateException(Problem.STORAGE, "The download could not be saved as ${target.name}")
        } finally {
            partial.delete()
        }
    }

    private fun text(url: String): String = open(url).use { reply ->
        val bytes = reply.body.readNBytesUpTo(MAX_TEXT_BYTES + 1)
        if (bytes.size > MAX_TEXT_BYTES) throw UpdateException(Problem.RELEASE, "The answer of $url is too long")
        String(bytes, Charsets.UTF_8)
    }

    private fun open(url: String): Reply {
        val reply = http.get(url)
        if (reply.status == HttpURLConnection.HTTP_OK) return reply
        reply.close()
        if (reply.status == HttpURLConnection.HTTP_NOT_FOUND) throw UpdateException(Problem.RELEASE, "Not found: $url")
        throw IOException("$url answered with HTTP ${reply.status}")
    }
}

/** `InputStream.readNBytes` needs Android 13. */
private fun InputStream.readNBytesUpTo(limit: Int): ByteArray {
    val output = java.io.ByteArrayOutputStream()
    val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
    while (output.size() < limit) {
        val read = read(buffer, 0, minOf(buffer.size, limit - output.size()))
        if (read < 0) break
        output.write(buffer, 0, read)
    }
    return output.toByteArray()
}
