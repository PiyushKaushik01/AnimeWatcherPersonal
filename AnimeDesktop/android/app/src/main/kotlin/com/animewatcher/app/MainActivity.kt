package com.animewatcher.app

import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var nodeRuntime: NodeRuntime? = null
    private var nodeChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val runtime = NodeRuntime(applicationContext)
        nodeRuntime = runtime
        val runtimeChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NODE_CHANNEL)
        nodeChannel = runtimeChannel
        runtimeChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val port = call.argument<Int>("port") ?: 4000
                    val basePath = call.argument<String>("basePath") ?: ""
                    runtime.start(port, basePath, result)
                }
                "status" -> result.success(runtime.status())
                else -> result.notImplemented()
            }
        }

        // Hands a downloaded, checksum-verified update APK to Android's package
        // installer. Android still asks the user to confirm the update.
        val updaterChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL)
        updaterChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error(
                            "INVALID_ARGUMENT",
                            "No APK path was supplied.",
                            null,
                        )
                    } else {
                        installApk(path, result)
                    }
                }
                "canRequestPackageInstalls" -> result.success(canRequestPackageInstalls())
                else -> result.notImplemented()
            }
        }
    }

    private fun canRequestPackageInstalls(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()

    private fun installApk(path: String, result: MethodChannel.Result) {
        try {
            val apk = File(path)
            if (!apk.isFile) {
                result.error(
                    "APK_NOT_FOUND",
                    "The downloaded update file is missing.",
                    null,
                )
                return
            }
            if (!canRequestPackageInstalls()) {
                // Android 8+ requires the user to allow installs from this app
                // once. Open that screen; the app retries after the user
                // returns and grants it.
                val settingsIntent =
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName"),
                    )
                startActivity(settingsIntent)
                result.success(mapOf("needsPermission" to true))
                return
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
            val intent =
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    clipData = ClipData.newRawUri("AnimeWatcher update", uri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            startActivity(intent)
            result.success(mapOf("needsPermission" to false))
        } catch (t: Throwable) {
            result.error("INSTALL_FAILED", t.message ?: t.javaClass.name, null)
        }
    }

    companion object {
        private const val NODE_CHANNEL = "animewatcher/node"
        private const val UPDATER_CHANNEL = "animewatcher/updater"
    }
}
