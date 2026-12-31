package dev.mbconsulting.firetools.update

import java.io.File
import java.io.IOException
import java.security.MessageDigest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Plays GitHub: the latest release and its files. */
private class FakeGitHub : Http {
    var version = "0.1.7"
    var apk = "mock apk".toByteArray()
    var announcedSize: Int? = null
    var digest: String? = null
    var checksums: String? = "${hash(apk)}  fire-tools-mobile-v0.1.7.apk\n"
    var status = 200
    var offline = false
    val asked = mutableListOf<String>()

    override fun get(url: String): Reply {
        asked += url
        if (offline) throw IOException("mock: offline")
        if (status != 200) return Reply(status, ByteArray(0).inputStream())
        val assets = buildList {
            add("""{"name":"fire-tools-mobile-v$version.apk","size":${announcedSize ?: apk.size},"digest":${digest?.let { "\"sha256:$it\"" }}}""")
            if (checksums != null) add("""{"name":"SHA256SUMS","size":1,"digest":null}""")
        }
        val body = when (url) {
            "https://api.github.com/repos/$REPOSITORY/releases/latest" -> """{"tag_name":"v$version","assets":$assets}""".toByteArray()
            "https://github.com/$REPOSITORY/releases/download/v$version/SHA256SUMS" -> checksums!!.toByteArray()
            "https://github.com/$REPOSITORY/releases/download/v$version/fire-tools-mobile-v$version.apk" -> apk
            else -> return Reply(404, ByteArray(0).inputStream())
        }
        return Reply(200, body.inputStream())
    }

    fun downloads() = asked.count { it.endsWith(".apk") }
}

private fun hash(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes).hex()

class UpdaterTest {
    @get:Rule
    val temporary = TemporaryFolder()

    private val github = FakeGitHub()
    private val folder by lazy { File(temporary.root, "updates") }
    private var metered = false
    private var refusal: String? = null

    private fun updater(installed: Long = 2) = Updater(
        feed = ReleaseFeed(github),
        installedCode = installed,
        folder = folder,
        verify = { refusal?.let { reason -> throw UpdateException(Problem.VERIFICATION, reason) } },
        metered = { metered },
        now = { 1000 },
    )

    private fun files() = folder.list().orEmpty().toList()

    @Test
    fun `reads versions and checksums strictly`() {
        assertEquals(1L, versionCodeOf("0.1.0"))
        assertEquals(8L, versionCodeOf("0.2.7"))
        listOf("0.1", "v0.1.7", "0.1.7-beta", "../0.1.7", "0.1.9999999999").forEach { assertNull(it, versionCodeOf(it)) }
        assertEquals("0.1.7", versionOfApk(apkName("0.1.7")))
        assertNull(versionOfApk("fire-tools-mobile-v0.1.7.apk.part"))
        val sum = "a".repeat(64)
        assertEquals(sum, checksumIn("${"b".repeat(64)}  other.apk\n$sum *app.apk", "app.apk"))
        assertNull(checksumIn("$sum  app.apk.old", "app.apk"))
        assertNull(checksumIn("abc  app.apk", "app.apk"))
    }

    @Test
    fun `accepts the same signer or a proven successor only`() {
        assertTrue(sameSigner(setOf("a"), setOf("a"), emptySet()))
        assertTrue(sameSigner(setOf("a"), setOf("b"), setOf("a", "b")))
        assertFalse(sameSigner(setOf("a"), setOf("b"), setOf("b")))
        assertFalse(sameSigner(setOf("a"), setOf("a", "b"), emptySet()))
        assertFalse(sameSigner(emptySet(), emptySet(), emptySet()))
    }

    @Test
    fun `downloads a newer version`() {
        val state = updater().check(userAsked = false)
        assertEquals(UpdateState(Phase.READY, "0.1.7", 8, checkedAt = 1000), state)
        assertEquals(listOf(apkName("0.1.7")), files())
    }

    @Test
    fun `the installed version and older ones are not offered`() {
        listOf(8L, 9L).forEach { installed ->
            assertEquals(UpdateState(Phase.CURRENT, "0.1.7", checkedAt = 1000), updater(installed).check(userAsked = true))
        }
        assertEquals(0, github.downloads())
    }

    @Test
    fun `waits for the user on a metered network`() {
        metered = true
        val updater = updater()
        assertEquals(Phase.AVAILABLE, updater.check(userAsked = false).phase)
        assertEquals(0, github.downloads())
        assertEquals(Phase.READY, updater.check(userAsked = true).phase)
    }

    @Test
    fun `accepts GitHub's digest without a checksum file, and refuses a release with neither`() {
        github.checksums = null
        assertEquals(Problem.RELEASE, updater().check(userAsked = true).problem)
        github.digest = hash(github.apk)
        assertEquals(Phase.READY, updater().check(userAsked = true).phase)
    }

    @Test
    fun `refuses checksums that disagree or do not match`() {
        github.digest = "c".repeat(64)
        assertEquals(Problem.RELEASE, updater().check(userAsked = true).problem)
        github.checksums = null
        assertEquals(Problem.VERIFICATION, updater().check(userAsked = true).problem)
        assertEquals(emptyList<String>(), files())
    }

    @Test
    fun `refuses a download of another size`() {
        github.announcedSize = 9
        assertEquals(Problem.NETWORK, updater().check(userAsked = true).problem)
        github.announcedSize = 7
        assertEquals(Problem.VERIFICATION, updater().check(userAsked = true).problem)
        github.announcedSize = 0
        assertEquals(Problem.RELEASE, updater().check(userAsked = true).problem)
        assertEquals(emptyList<String>(), files())
    }

    @Test
    fun `deletes an APK that is not an update of this app`() {
        refusal = "mock: another key"
        assertEquals(UpdateState(Phase.IDLE, checkedAt = 1000, problem = Problem.VERIFICATION), updater().check(userAsked = true))
        assertEquals(emptyList<String>(), files())
    }

    @Test
    fun `a failed check keeps the update that is ready`() {
        val updater = updater()
        updater.check(userAsked = true)
        github.offline = true
        val state = updater.check(userAsked = true)
        assertEquals(Phase.READY, state.phase)
        assertEquals(Problem.NETWORK, state.problem)
        assertEquals(apkName("0.1.7"), updater.readyApk()?.name)
    }

    @Test
    fun `an answer that is not usable is reported`() {
        github.status = 403
        assertEquals(Problem.NETWORK, updater().check(userAsked = true).problem)
        github.status = 404
        assertEquals(Problem.RELEASE, updater().check(userAsked = true).problem)
        github.status = 200
        github.version = "nightly"
        assertEquals(Problem.RELEASE, updater().check(userAsked = true).problem)
    }

    @Test
    fun `stopping leaves no file and no problem`() {
        val state = updater().check(userAsked = false, stopped = { true })
        assertEquals(UpdateState(Phase.IDLE, checkedAt = 1000), state)
        assertEquals(emptyList<String>(), files())
    }

    @Test
    fun `picks up a downloaded update and removes old files`() {
        folder.mkdirs()
        listOf(apkName("0.1.1"), apkName("0.1.5"), apkName("0.1.6"), "x.apk.part").forEach { File(folder, it).writeText("mock") }
        val updater = updater()
        assertEquals("0.1.6", updater.exclusive { updater.state.version })
        assertEquals(listOf(apkName("0.1.6")), files())
        assertEquals("0.1.7", updater.check(userAsked = false).version)
        assertEquals(listOf(apkName("0.1.7")), files())
    }

    @Test
    fun `a file that changed on disk is downloaded again`() {
        val updater = updater()
        updater.check(userAsked = true)
        updater.check(userAsked = true)
        assertEquals(1, github.downloads())
        File(folder, apkName("0.1.7")).writeText("changed")
        updater.check(userAsked = true)
        assertEquals(2, github.downloads())
    }
}
