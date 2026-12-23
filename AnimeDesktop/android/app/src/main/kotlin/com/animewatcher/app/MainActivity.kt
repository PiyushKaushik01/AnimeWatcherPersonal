package com.animewatcher.app

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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
    }

    companion object {
        private const val NODE_CHANNEL = "animewatcher/node"
    }
}
