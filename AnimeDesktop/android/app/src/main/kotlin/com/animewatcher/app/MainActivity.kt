package com.animewatcher.app

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var initialLink: String? = null
    private var channel: MethodChannel? = null
    private var nodeRuntime: NodeRuntime? = null
    private var nodeChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Cold start: keep the intent that launched the app so Dart can read
        // it once the router exists. Recreating the activity also re-reads it.
        initialLink = intent?.dataString
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = methodChannel
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialLink" -> {
                    result.success(initialLink)
                    // Consume it so a configuration change or engine restart
                    // cannot navigate to the same invite twice.
                    initialLink = null
                }
                else -> result.notImplemented()
            }
        }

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
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = intent.dataString
        if (link.isNullOrEmpty()) return
        val methodChannel = channel
        if (methodChannel != null) {
            methodChannel.invokeMethod("onLink", link)
        } else {
            initialLink = link
        }
    }

    companion object {
        private const val CHANNEL = "animewatcher/deeplinks"
        private const val NODE_CHANNEL = "animewatcher/node"
    }
}
