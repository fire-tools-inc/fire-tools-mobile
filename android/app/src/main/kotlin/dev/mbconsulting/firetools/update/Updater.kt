package dev.mbconsulting.firetools.update

import android.util.Log
import java.io.File
import java.io.IOException
import java.io.InterruptedIOException
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

internal const val TAG = "FireToolsUpdate"

internal enum class Phase { IDLE, CHECKING, CURRENT, AVAILABLE, DOWNLOADING, READY, INSTALLING }

internal data class UpdateState(
    val phase: Phase,
    val version: String? = null,
    val size: Long = 0,
    val done: Long = 0,
    /** When GitHub last answered. */
    val checkedAt: Long? = null,
    val problem: Problem? = null,
    val detail: String? = null,
)

/** True for the same signer, or for a new key whose APK proves that it replaces the installed one. */
internal fun sameSigner(installed: Set<String>, update: Set<String>, updateHistory: Set<String>): Boolean = when {
    installed.isEmpty() || update.isEmpty() -> false
    installed == update -> true
    else -> installed.size == 1 && update.size == 1 && installed.single() in updateHistory
}

/** Finds, downloads and checks new versions. [verify] throws when an APK is not an update of this app. */
internal class Updater(
    private val feed: ReleaseFeed,
    private val installedCode: Long,
    private val folder: File,
    private val verify: (File) -> Unit,
    private val metered: () -> Boolean,
    private val now: () -> Long = System::currentTimeMillis,
    private val onChange: (UpdateState) -> Unit = {},
) {
    private val lock = ReentrantLock()
    private var restored = false

    @Volatile
    var state = UpdateState(Phase.IDLE)
        private set

    fun change(next: UpdateState): UpdateState {
        state = next
        onChange(next)
        return next
    }

    /** One check, download or install at a time, after an update downloaded earlier was picked up. */
    fun <T> exclusive(action: () -> T): T = lock.withLock {
        restore()
        action()
    }

    fun readyApk(): File? = state.takeIf { it.phase == Phase.READY }?.let(::apkOf)?.takeIf { it.exists() }

    /** Without [userAsked] nothing is downloaded on a metered network. */
    fun check(userAsked: Boolean, stopped: () -> Boolean = { false }): UpdateState = exclusive {
        val before = state
        if (before.phase == Phase.INSTALLING) return@exclusive before
        val kept = before.takeIf { it.phase == Phase.READY && apkOf(it).exists() }?.copy(problem = null, detail = null)
        var checkedAt = before.checkedAt
        change(UpdateState(Phase.CHECKING, checkedAt = checkedAt))
        try {
            val release = feed.latest()
            checkedAt = now()
            if (release.versionCode <= installedCode) {
                clean(except = null)
                return@exclusive change(UpdateState(Phase.CURRENT, release.version, checkedAt = checkedAt))
            }
            val apk = File(folder, release.fileName)
            val checksum = feed.checksum(release)
            if (!apk.exists() || sha256(apk) != checksum) {
                if (!userAsked && metered()) {
                    val waiting = kept?.copy(checkedAt = checkedAt)
                    return@exclusive change(waiting ?: UpdateState(Phase.AVAILABLE, release.version, release.size, checkedAt = checkedAt))
                }
                download(release, checksum, apk, checkedAt, stopped)
            }
            try {
                verify(apk)
            } catch (e: UpdateException) {
                apk.delete()
                throw e
            }
            clean(except = apk)
            change(UpdateState(Phase.READY, release.version, release.size, checkedAt = checkedAt))
        } catch (e: InterruptedIOException) {
            // Also a timeout, which is a network problem.
            val problem = if (stopped()) null else Problem.NETWORK
            Log.w(TAG, "The update check ended early", e)
            change((kept ?: UpdateState(Phase.IDLE)).copy(checkedAt = checkedAt, problem = problem))
        } catch (e: IOException) {
            Log.w(TAG, "The update check failed", e)
            val problem = (e as? UpdateException)?.problem ?: Problem.NETWORK
            change((kept ?: UpdateState(Phase.IDLE)).copy(checkedAt = checkedAt, problem = problem))
        }
    }

    private fun download(release: Release, checksum: String, apk: File, checkedAt: Long, stopped: () -> Boolean) {
        if (!folder.isDirectory && !folder.mkdirs()) throw UpdateException(Problem.STORAGE, "The update folder could not be created")
        // The installer makes its own copy.
        if (folder.usableSpace < release.size * 2) {
            throw UpdateException(Problem.STORAGE, "${release.version} needs ${release.size * 2} bytes, ${folder.usableSpace} are free")
        }
        Log.i(TAG, "Downloading ${release.version}")
        var percent = -1L
        feed.download(release, checksum, apk, stopped) { done ->
            val next = done * 100 / release.size
            if (next != percent) {
                percent = next
                change(UpdateState(Phase.DOWNLOADING, release.version, release.size, done, checkedAt))
            }
        }
    }

    private fun restore() {
        if (restored) return
        restored = true
        val ready = folder.listFiles().orEmpty()
            .filter { (versionOfApk(it.name)?.let(::versionCodeOf) ?: 0) > installedCode }
            .maxByOrNull { versionOfApk(it.name)?.let(::versionCodeOf) ?: 0 }
        clean(except = ready)
        if (ready == null) return
        try {
            verify(ready)
            change(UpdateState(Phase.READY, versionOfApk(ready.name), ready.length()))
        } catch (e: UpdateException) {
            Log.w(TAG, "Removed a downloaded update that failed its check", e)
            ready.delete()
        }
    }

    private fun clean(except: File?) {
        folder.listFiles().orEmpty().filter { it != except }.forEach {
            if (!it.delete()) Log.w(TAG, "${it.name} could not be deleted")
        }
    }

    private fun apkOf(state: UpdateState) = File(folder, apkName(state.version.orEmpty()))
}
