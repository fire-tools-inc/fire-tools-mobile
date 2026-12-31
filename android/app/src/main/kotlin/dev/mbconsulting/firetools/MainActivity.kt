package dev.mbconsulting.firetools

import android.content.Intent
import android.os.Bundle
import dev.mbconsulting.firetools.update.AppUpdates
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val updates by lazy { AppUpdates.get(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val fromHistory = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        updates.start(install = savedInstanceState == null && !fromHistory && intent.action == AppUpdates.ACTION_INSTALL)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action == AppUpdates.ACTION_INSTALL) updates.install()
    }

    override fun onResume() {
        super.onResume()
        updates.resumed()
    }

    override fun onPause() {
        updates.paused()
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.mbconsulting.firetools/updates")
        updates.listener = { channel.invokeMethod("changed", it) }
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> return@setMethodCallHandler result.success(updates.status())
                "check" -> updates.check()
                "install" -> updates.install()
                "setAutomatic" -> updates.setAutomatic(call.arguments == true)
                "askNotifications" -> updates.askNotifications(this)
                else -> return@setMethodCallHandler result.notImplemented()
            }
            result.success(null)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        updates.listener = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
