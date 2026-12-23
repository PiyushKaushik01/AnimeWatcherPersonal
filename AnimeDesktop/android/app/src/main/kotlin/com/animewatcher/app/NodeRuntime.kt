package com.animewatcher.app

import android.content.Context
import android.content.res.AssetManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/**
 * Runs the bundled nodejs-mobile runtime inside the app process.
 *
 * nodejs-mobile is a shared library (libnode.so), not an executable, so Node's
 * event loop lives on a background thread of this process. The server files
 * and runtime node_modules ship under assets/anivexa-server and are copied to
 * app-private storage on first launch or after an app update.
 */
class NodeRuntime(private val context: Context) {
    private val executor =
        Executors.newSingleThreadExecutor { runnable ->
            Thread(runnable, "anivexa-node-start").apply { isDaemon = true }
        }
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile private var nodeThread: Thread? = null
    @Volatile private var nodeExitCode: Int? = null
    @Volatile private var serverDirPath: String = ""

    private val logFile: File
        get() = File(context.filesDir, "anivexa-node.log")

    fun start(port: Int, basePath: String, result: MethodChannel.Result) {
        executor.execute {
            var failure: String? = null
            var payload: Map<String, Any?>? = null
            try {
                payload = startBlocking(port, basePath)
            } catch (t: Throwable) {
                failure = t.message ?: t.javaClass.name
            }
            mainHandler.post {
                if (failure != null) {
                    result.error("NODE_START_FAILED", failure, null)
                } else {
                    result.success(payload)
                }
            }
        }
    }

    fun status(): Map<String, Any?> =
        mapOf(
            "running" to (nodeThread?.isAlive == true),
            "exitCode" to nodeExitCode,
            "logPath" to logFile.absolutePath,
            "serverDir" to serverDirPath,
        )

    private fun startBlocking(port: Int, basePath: String): Map<String, Any?> {
        val existing = nodeThread
        if (existing?.isAlive == true) {
            return payload(alreadyRunning = true)
        }
        if (existing != null) {
            // node::Start cannot safely be invoked a second time in the same
            // process. Surface the exit code and leave restarting to the app.
            throw IllegalStateException(
                "The bundled Node runtime stopped (exit code ${nodeExitCode ?: "unknown"}). " +
                    "Restart AnimeWatcher to start the streaming server again.",
            )
        }

        val serverDir = prepareServerAssets()
        serverDirPath = serverDir.absolutePath
        loadNativeLibraries()

        val homeDir = File(context.filesDir, "anivexa-home").apply { mkdirs() }
        val tmpDir = File(context.cacheDir, "anivexa-tmp").apply { mkdirs() }
        if (logFile.exists() && logFile.length() > 2L * 1024L * 1024L) {
            runCatching { logFile.delete() }
        }

        val nativeLibDir = context.applicationInfo.nativeLibraryDir
        val scriptPath = File(serverDir, "server.js").absolutePath
        val thread =
            Thread({
                val code =
                    try {
                        nativeStart(
                            arrayOf("node", scriptPath),
                            serverDir.absolutePath,
                            nativeLibDir,
                            homeDir.absolutePath,
                            tmpDir.absolutePath,
                            port,
                            basePath,
                            Process.myPid(),
                            logFile.absolutePath,
                        )
                    } catch (t: Throwable) {
                        appendLog(
                            "Failed to start the bundled Node runtime: " +
                                (t.message ?: t.javaClass.name),
                        )
                        -1
                    }
                nodeExitCode = code
            }, "anivexa-node")
        thread.isDaemon = true
        nodeThread = thread
        thread.start()
        return payload(alreadyRunning = false)
    }

    private fun payload(alreadyRunning: Boolean): Map<String, Any?> =
        mapOf(
            "ok" to true,
            "alreadyRunning" to alreadyRunning,
            "serverDir" to serverDirPath,
            "logPath" to logFile.absolutePath,
        )

    private fun loadNativeLibraries() {
        if (loaded) return
        synchronized(NodeRuntime::class.java) {
            if (loaded) return
            val previous = loadError
            if (previous != null) throw IllegalStateException(previous)
            try {
                System.loadLibrary("c++_shared")
                System.loadLibrary("node")
                System.loadLibrary("node_bridge")
                loaded = true
            } catch (t: Throwable) {
                val message =
                    "Could not load the bundled Node runtime: " +
                        (t.message ?: t.javaClass.name)
                loadError = message
                throw IllegalStateException(message, t)
            }
        }
    }

    private fun prepareServerAssets(): File {
        val target = File(context.filesDir, "anivexa-server")
        val stamp = File(context.filesDir, "anivexa-server.stamp")
        val wanted = assetVersionStamp()
        val stampMatches = runCatching { stamp.takeIf { it.isFile }?.readText() }.getOrNull() == wanted
        if (stampMatches && File(target, "server.js").isFile) return target

        target.deleteRecursively()
        target.mkdirs()
        copyAssetDirectory(context.assets, "anivexa-server", target)
        stamp.writeText(wanted)
        return target
    }

    private fun assetVersionStamp(): String {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        @Suppress("DEPRECATION")
        val code =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode
            } else {
                info.versionCode.toLong()
            }
        return "$code:${info.lastUpdateTime}"
    }

    private fun copyAssetDirectory(assets: AssetManager, assetPath: String, dest: File) {
        val entries = assets.list(assetPath) ?: emptyArray()
        if (entries.isEmpty()) {
            dest.parentFile?.mkdirs()
            try {
                assets.open(assetPath).use { input ->
                    dest.outputStream().use { output -> input.copyTo(output) }
                }
            } catch (_: IOException) {
                // An empty directory has nothing to copy.
            }
            return
        }
        dest.mkdirs()
        for (entry in entries) {
            copyAssetDirectory(assets, "$assetPath/$entry", File(dest, entry))
        }
    }

    private fun appendLog(line: String) {
        try {
            logFile.appendText("$line\n")
        } catch (_: Throwable) {
            // Logging must never hide the original failure.
        }
    }

    private external fun nativeStart(
        arguments: Array<String>,
        workingDir: String,
        nativeLibDir: String,
        homeDir: String,
        tmpDir: String,
        port: Int,
        basePath: String,
        parentPid: Int,
        logPath: String,
    ): Int

    companion object {
        @Volatile private var loaded = false
        @Volatile private var loadError: String? = null
    }
}
