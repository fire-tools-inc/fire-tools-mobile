package dev.mbconsulting.firetools.update

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.widget.Toast
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.IntentCompat
import androidx.core.content.edit
import androidx.core.content.pm.PackageInfoCompat
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import dev.mbconsulting.firetools.BuildConfig
import dev.mbconsulting.firetools.MainActivity
import dev.mbconsulting.firetools.R
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Keeps the app up to date from its GitHub releases. Shared by the screen and the background check.
 * Android asks the user to confirm every install.
 */
internal class AppUpdates private constructor(private val context: Context) {
    private val packages = context.packageManager
    private val preferences = context.getSharedPreferences("app-updates", Context.MODE_PRIVATE)
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val installed = packageInfo()
    private val installedCode = PackageInfoCompat.getLongVersionCode(installed)
    private val updater = Updater(
        feed = ReleaseFeed(),
        installedCode = installedCode,
        folder = File(context.cacheDir, "updates"),
        verify = ::verify,
        metered = { context.getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered },
        onChange = { publish() },
    )

    private class Session(val id: Int, val update: UpdateState, val awaitingUser: Boolean = false)

    @Volatile
    private var session: Session? = null

    @Volatile
    private var inFront = false
    private var started = false

    /** Called on the main thread with every change. */
    var listener: ((Map<String, Any?>) -> Unit)? = null

    /** False for debug builds and builds signed with another key: Android would refuse the update. */
    val enabled = !BuildConfig.DEBUG && BuildConfig.RELEASE_CERTIFICATE in signersOf(installed).current

    private val automatic get() = preferences.getBoolean(AUTOMATIC, true)

    fun status(): Map<String, Any?>? {
        if (!enabled) return null
        val state = updater.state
        return mapOf(
            "automatic" to automatic,
            "notifications" to NotificationManagerCompat.from(context).areNotificationsEnabled(),
            "phase" to state.phase.name.lowercase(),
            "version" to state.version,
            "size" to state.size,
            "done" to state.done,
            "checkedAt" to state.checkedAt,
            "problem" to state.problem?.name?.lowercase(),
            "detail" to state.detail,
        )
    }

    private fun publish() {
        main.post { status()?.let { listener?.invoke(it) } }
    }

    /** The app was opened, with [install] from the notification of an update. */
    fun start(install: Boolean) {
        if (!enabled) return
        createChannel()
        schedule()
        val first = !started
        started = true
        if (install) {
            install()
        } else if (first) {
            executor.execute {
                if (automatic) checkAutomatically { false } else updater.exclusive { }
            }
        }
    }

    fun setAutomatic(automatic: Boolean) {
        if (!enabled) return
        preferences.edit { putBoolean(AUTOMATIC, automatic) }
        schedule()
        publish()
    }

    /** The user asked: downloads on any network. */
    fun check() {
        if (enabled) executor.execute { updater.check(userAsked = true) }
    }

    fun checkAutomatically(stopped: () -> Boolean): UpdateState {
        val state = updater.check(userAsked = false) { stopped() || !automatic }
        if (state.phase == Phase.READY && !inFront) announce(state.version.orEmpty())
        return state
    }

    private fun schedule() {
        val work = WorkManager.getInstance(context)
        if (!automatic) {
            work.cancelUniqueWork(PERIODIC)
            return
        }
        val request = PeriodicWorkRequest.Builder(UpdateWorker::class.java, 12, TimeUnit.HOURS)
            .setConstraints(
                Constraints.Builder().setRequiredNetworkType(NetworkType.UNMETERED).setRequiresBatteryNotLow(true).build(),
            )
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.MINUTES)
            .build()
        work.enqueueUniquePeriodicWork(PERIODIC, ExistingPeriodicWorkPolicy.UPDATE, request)
    }

    /** Hands the update to Android. The first time, the user has to allow this app to install apps. */
    fun install() {
        if (!enabled) return
        executor.execute {
            if (updater.exclusive { updater.state.phase != Phase.INSTALLING && updater.readyApk() == null }) {
                // Android may clear the cache between the notification and the tap.
                updater.check(userAsked = true)
            }
            updater.exclusive { updater.readyApk()?.let { startInstall(updater.state, it) } }
        }
    }

    private fun startInstall(update: UpdateState, apk: File) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packages.canRequestPackageInstalls()) {
            preferences.edit { putLong(PERMISSION_ASKED, System.currentTimeMillis()) }
            main.post { askToInstallApps() }
            return
        }
        preferences.edit { remove(PERMISSION_ASKED) }
        NotificationManagerCompat.from(context).cancel(NOTIFICATION)
        updater.change(update.copy(phase = Phase.INSTALLING, problem = null, detail = null))
        val installer = packages.packageInstaller
        var id = -1
        try {
            session = null
            installer.mySessions.forEach { old -> runCatching { installer.abandonSession(old.sessionId) } }
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            params.setAppPackageName(context.packageName)
            params.setSize(apk.length())
            id = installer.createSession(params)
            session = Session(id, update)
            installer.openSession(id).use { open ->
                open.openWrite("update.apk", 0, apk.length()).use { output ->
                    apk.inputStream().use { it.copyTo(output) }
                    open.fsync(output)
                }
                // The installer adds the result to the intent.
                val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
                val result = PendingIntent.getBroadcast(
                    context,
                    id,
                    Intent(context, InstallReceiver::class.java),
                    PendingIntent.FLAG_UPDATE_CURRENT or mutable,
                )
                open.commit(result.intentSender)
            }
            Log.i(TAG, "Installing ${update.version}")
        } catch (e: IOException) {
            installNotStarted(id, update, e)
        } catch (e: RuntimeException) {
            // The installer reports its own failures as unchecked exceptions.
            installNotStarted(id, update, e)
        }
    }

    private fun installNotStarted(id: Int, update: UpdateState, cause: Exception) {
        Log.e(TAG, "The install of ${update.version} could not start", cause)
        session = null
        if (id >= 0) runCatching { packages.packageInstaller.abandonSession(id) }
        updater.change(update.copy(problem = Problem.INSTALL, detail = cause.message ?: cause.javaClass.simpleName))
    }

    private fun askToInstallApps() {
        try {
            context.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            Toast.makeText(context, R.string.update_allow_installs, Toast.LENGTH_LONG).show()
        } catch (e: RuntimeException) {
            Log.e(TAG, "The page that allows installs could not be opened", e)
            updater.change(updater.state.copy(problem = Problem.INSTALL, detail = e.message ?: e.javaClass.simpleName))
        }
    }

    /**
     * The app is on screen again. Continues the install when the user came back from allowing it, and offers
     * the update again when they left Android's question unanswered.
     */
    fun resumed() {
        inFront = true
        if (!enabled) return
        session?.takeIf { it.awaitingUser && updater.state.phase == Phase.INSTALLING }?.let { updater.change(it.update) }
        publish()
        val asked = preferences.getLong(PERMISSION_ASKED, 0)
        if (asked == 0L || Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !packages.canRequestPackageInstalls()) return
        preferences.edit { remove(PERMISSION_ASKED) }
        if (System.currentTimeMillis() - asked < PERMISSION_WAIT_MS) install()
    }

    fun paused() {
        inFront = false
    }

    /** False for a session that was replaced by a newer one. */
    fun awaitingUser(id: Int): Boolean {
        val current = session?.takeIf { it.id == id } ?: return false
        session = Session(id, current.update, awaitingUser = true)
        return true
    }

    fun installEnded(id: Int, status: Int, message: String?) {
        val update = session?.takeIf { it.id == id }?.update ?: return
        session = null
        when (status) {
            PackageInstaller.STATUS_SUCCESS -> updater.change(UpdateState(Phase.IDLE))
            PackageInstaller.STATUS_FAILURE_ABORTED -> updater.change(update)
            else -> {
                Log.e(TAG, "The install of ${update.version} failed with status $status: $message")
                updater.change(update.copy(problem = Problem.INSTALL, detail = message ?: "status $status"))
            }
        }
    }

    /** Asks once. New versions also show in the app, so a refusal changes nothing else. */
    fun askNotifications(activity: Activity) {
        if (!enabled || !automatic || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (preferences.getBoolean(NOTIFICATIONS_ASKED, false)) return
        if (activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        preferences.edit { putBoolean(NOTIFICATIONS_ASKED, true) }
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATION_REQUEST)
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        context.getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, context.getString(R.string.update_channel), NotificationManager.IMPORTANCE_DEFAULT),
        )
    }

    /** One notification per version. */
    @SuppressLint("MissingPermission") // areNotificationsEnabled covers it.
    private fun announce(version: String) {
        val notifications = NotificationManagerCompat.from(context)
        if (!notifications.areNotificationsEnabled() || preferences.getString(ANNOUNCED, null) == version) return
        createChannel()
        val open = PendingIntent.getActivity(
            context,
            0,
            Intent(context, MainActivity::class.java).setAction(ACTION_INSTALL),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        notifications.notify(
            NOTIFICATION,
            NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(context.getString(R.string.update_ready_title, version))
                .setContentText(context.getString(R.string.update_ready_text))
                .setContentIntent(open)
                .setAutoCancel(true)
                .build(),
        )
        preferences.edit { putString(ANNOUNCED, version) }
    }

    /** Refuses an APK that is another app, not newer, or signed with another key than this one. */
    @Suppress("DEPRECATION")
    private fun verify(apk: File) {
        val update = packages.getPackageArchiveInfo(apk.path, SIGNING_FLAGS)
            ?: throw UpdateException(Problem.VERIFICATION, "The download is not an Android app")
        if (update.packageName != context.packageName) {
            throw UpdateException(Problem.VERIFICATION, "The download is another app: ${update.packageName}")
        }
        val code = PackageInfoCompat.getLongVersionCode(update)
        if (code <= installedCode) throw UpdateException(Problem.VERIFICATION, "The download has version code $code, not above $installedCode")
        val signers = signersOf(update)
        if (!sameSigner(signersOf(installed).current, signers.current, signers.history)) {
            throw UpdateException(Problem.VERIFICATION, "The download is signed with another key than this app")
        }
    }

    @Suppress("DEPRECATION")
    private fun packageInfo(): PackageInfo = packages.getPackageInfo(context.packageName, SIGNING_FLAGS)

    companion object {
        const val ACTION_INSTALL = "dev.mbconsulting.firetools.action.INSTALL_UPDATE"
        private const val AUTOMATIC = "automatic"
        private const val ANNOUNCED = "announced"
        private const val NOTIFICATIONS_ASKED = "notifications-asked"
        private const val PERMISSION_ASKED = "install-permission-asked-at"
        private const val PERMISSION_WAIT_MS = 10 * 60 * 1000L
        private const val PERIODIC = "update-check"
        private const val CHANNEL = "app-updates"
        private const val NOTIFICATION = 1
        private const val NOTIFICATION_REQUEST = 8471

        @SuppressLint("StaticFieldLeak") // The application context.
        @Volatile
        private var instance: AppUpdates? = null

        fun get(context: Context): AppUpdates = instance ?: synchronized(this) {
            instance ?: AppUpdates(context.applicationContext).also { instance = it }
        }
    }
}

/** Some versions, Android 9 and 10 among them, read the certificates of an APK file only with GET_SIGNATURES. */
@Suppress("DEPRECATION")
private val SIGNING_FLAGS =
    PackageManager.GET_SIGNATURES or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) PackageManager.GET_SIGNING_CERTIFICATES else 0)

private class Signers(val current: Set<String>, val history: Set<String>)

@Suppress("DEPRECATION")
private fun signersOf(info: PackageInfo): Signers {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return Signers(digests(info.signatures), emptySet())
    val signing = info.signingInfo ?: return Signers(emptySet(), emptySet())
    val history = if (signing.hasMultipleSigners()) null else signing.signingCertificateHistory
    return Signers(digests(signing.apkContentsSigners), digests(history))
}

private fun digests(signatures: Array<out Signature>?): Set<String> =
    signatures.orEmpty().map { MessageDigest.getInstance("SHA-256").digest(it.toByteArray()).hex() }.toSet()

/** The twice-daily check. */
internal class UpdateWorker(context: Context, parameters: WorkerParameters) : Worker(context, parameters) {
    override fun doWork(): Result {
        val updates = AppUpdates.get(applicationContext)
        if (!updates.enabled) return Result.success()
        val state = updates.checkAutomatically { isStopped }
        // A broken release does not get better by asking again soon; the next check may find a new one.
        return if (state.problem == Problem.NETWORK && runAttemptCount < MAX_RETRIES) Result.retry() else Result.success()
    }

    private companion object {
        const val MAX_RETRIES = 3
    }
}

/** The result of an install, and Android's question to the user before it. */
internal class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val updates = AppUpdates.get(context)
        val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status != PackageInstaller.STATUS_PENDING_USER_ACTION) {
            updates.installEnded(id, status, intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE))
            return
        }
        if (!updates.awaitingUser(id)) return
        val question = IntentCompat.getParcelableExtra(intent, Intent.EXTRA_INTENT, Intent::class.java)
        if (question == null) {
            updates.installEnded(id, PackageInstaller.STATUS_FAILURE, "no confirmation screen")
            return
        }
        context.startActivity(question.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
