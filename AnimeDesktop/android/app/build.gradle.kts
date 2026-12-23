import groovy.json.JsonSlurper
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.security.MessageDigest
import java.util.Base64
import java.util.Properties
import java.util.zip.GZIPInputStream
import java.util.zip.ZipFile

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing lives outside version control in android/key.properties:
//   storePassword=…
//   keyPassword=…
//   keyAlias=…
//   storeFile=app/upload-keystore.jks
// Without it a release build still works, signed with the debug key, so the
// project can be tried before a real upload key is created.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

// ---------------------------------------------------------------------------
// Bundled Android streaming runtime
//
// Android cannot execute the desktop `node server.js` path: there is no Node
// executable or shell. Instead the APK carries nodejs-mobile's libnode.so,
// a tiny JNI entry point (cpp/node_bridge.cpp), the server JS sources and the
// runtime npm packages. The wreq-js Android binding is packaged as a JNI
// library so Android 10+ can dlopen it from the app's nativeLibraryDir; a
// small JS shim under node_modules/@wreq-js/binding-android-arm64 loads it.
//
// Downloads are pinned and verified, then cached in Gradle's user home. This
// task runs before CMake configuration, asset merging and jniLibs merging.
// ---------------------------------------------------------------------------
val nodeRuntimeVersion = "18.20.4"
val nodeRuntimeUrl =
    "https://github.com/nodejs-mobile/nodejs-mobile/releases/download/" +
        "v$nodeRuntimeVersion/nodejs-mobile-v$nodeRuntimeVersion-android.zip"
val nodeRuntimeSha256 = "BD7321EAA1A7602FBE0BB87302DF2D79D87835CF4363FBDD17C350DBB485C2AF"

val wreqBindingUrl =
    "https://registry.npmjs.org/@wreq-js/binding-android-arm64/-/binding-android-arm64-3.2.0.tgz"
val wreqBindingSha256 = "CF23EF3937317383BD49DC956C6FF4A01A951CA70FA6493C0D2735C6AAAAD594"

val runtimeNpmPackages = listOf(
    "dotenv",
    "socks",
    "ip-address",
    "smart-buffer",
    "undici",
    "wreq-js",
)

val repoRoot = rootProject.projectDir.parentFile.parentFile
val runtimeCacheDir = gradle.gradleUserHomeDir.resolve("caches/anivexa-android-runtime")
val generatedRuntimeDir = layout.buildDirectory.dir("generated/anivexaRuntime").get().asFile
val generatedJniLibsDir = File(generatedRuntimeDir, "jniLibs")
val generatedAssetsDir = File(generatedRuntimeDir, "assets")

fun sha256Of(file: File): String {
    val digest = MessageDigest.getInstance("SHA-256")
    file.inputStream().buffered().use { input ->
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            digest.update(buffer, 0, count)
        }
    }
    return digest.digest().joinToString("") { "%02x".format(it) }
}

fun sha512Base64Of(file: File): String {
    val digest = MessageDigest.getInstance("SHA-512")
    file.inputStream().buffered().use { input ->
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            digest.update(buffer, 0, count)
        }
    }
    return Base64.getEncoder().encodeToString(digest.digest())
}

fun downloadToFile(url: String, destination: File) {
    destination.parentFile.mkdirs()
    val part = File(destination.parentFile, destination.name + ".part")
    if (part.exists()) part.delete()
    val connection = URI(url).toURL().openConnection() as HttpURLConnection
    connection.instanceFollowRedirects = true
    connection.connectTimeout = 30_000
    connection.readTimeout = 180_000
    connection.setRequestProperty("User-Agent", "AnimeWatcher-Android-Build")
    try {
        val status = connection.responseCode
        if (status !in 200..299) {
            throw GradleException("Download failed (HTTP $status): $url")
        }
        connection.inputStream.use { input ->
            part.outputStream().buffered().use { output -> input.copyTo(output) }
        }
    } finally {
        connection.disconnect()
    }
    if (destination.exists()) destination.delete()
    if (!part.renameTo(destination)) {
        part.copyTo(destination, overwrite = true)
        part.delete()
    }
}

fun ensureCachedFile(url: String, destination: File, expectedSha256: String) {
    if (destination.isFile && sha256Of(destination).equals(expectedSha256, ignoreCase = true)) {
        return
    }
    downloadToFile(url, destination)
    val actual = sha256Of(destination)
    if (!actual.equals(expectedSha256, ignoreCase = true)) {
        destination.delete()
        throw GradleException(
            "Checksum mismatch for $url (expected $expectedSha256, got $actual)",
        )
    }
}

fun readFullyOrEof(input: InputStream, buffer: ByteArray): Boolean {
    var offset = 0
    while (offset < buffer.size) {
        val count = input.read(buffer, offset, buffer.size - offset)
        if (count < 0) return offset > 0
        offset += count
    }
    return true
}

fun copyExactly(input: InputStream, output: OutputStream, bytes: Long) {
    var remaining = bytes
    val buffer = ByteArray(64 * 1024)
    while (remaining > 0) {
        val wanted = minOf(buffer.size.toLong(), remaining).toInt()
        val count = input.read(buffer, 0, wanted)
        if (count < 0) throw GradleException("Unexpected end of tar archive")
        output.write(buffer, 0, count)
        remaining -= count
    }
}

fun skipExactly(input: InputStream, bytes: Long) {
    var remaining = bytes
    val buffer = ByteArray(8 * 1024)
    while (remaining > 0) {
        val wanted = minOf(buffer.size.toLong(), remaining).toInt()
        val count = input.read(buffer, 0, wanted)
        if (count < 0) throw GradleException("Unexpected end of tar archive")
        remaining -= count
    }
}

fun extractTarGz(archive: File, destination: File) {
    destination.mkdirs()
    val root = destination.canonicalFile
    GZIPInputStream(archive.inputStream().buffered()).use { input ->
        val header = ByteArray(512)
        var pendingLongName: String? = null
        while (readFullyOrEof(input, header)) {
            if (header.all { it == 0.toByte() }) break
            fun field(start: Int, length: Int): String =
                String(header, start, length, Charsets.UTF_8).trimEnd('\u0000')
            val name = field(0, 100)
            val sizeText = field(124, 12).trim()
            val size = if (sizeText.isEmpty()) 0L else sizeText.toLong(8)
            val type = header[156].toInt().toChar()
            val prefix = field(345, 155)
            val fullName = if (prefix.isEmpty()) name else "$prefix/$name"
            val padding = ((512 - (size % 512)) % 512).toInt()

            if (type == 'L') {
                val data = ByteArray(size.toInt())
                var offset = 0
                while (offset < data.size) {
                    val count = input.read(data, offset, data.size - offset)
                    if (count < 0) throw GradleException("Truncated tar long name")
                    offset += count
                }
                pendingLongName = String(data, Charsets.UTF_8).trimEnd('\u0000')
                skipExactly(input, padding.toLong())
                continue
            }

            if (type == '0' || type == '\u0000' || type == '7') {
                val effectiveName = pendingLongName ?: fullName
                pendingLongName = null
                val safeName = effectiveName.removePrefix("./")
                val target = File(destination, safeName).canonicalFile
                if (target != root && !target.path.startsWith(root.path + File.separator)) {
                    throw GradleException("Unsafe tar path: $effectiveName")
                }
                target.parentFile.mkdirs()
                FileOutputStream(target).use { output ->
                    copyExactly(input, output, size)
                }
            } else {
                pendingLongName = null
                skipExactly(input, size)
            }
            skipExactly(input, padding.toLong())
        }
    }
}

fun copyTree(source: File, destination: File, exclude: (String) -> Boolean = { false }) {
    if (!source.exists()) throw GradleException("Missing runtime source: $source")
    if (source.isFile) {
        if (exclude(source.name)) return
        destination.parentFile.mkdirs()
        source.copyTo(destination, overwrite = true)
        return
    }
    source.walkTopDown().forEach { item ->
        val relative = item.relativeTo(source).invariantSeparatorsPath
        if (relative == "." || exclude(relative)) return@forEach
        val target = File(destination, relative)
        if (item.isDirectory) {
            target.mkdirs()
        } else {
            target.parentFile.mkdirs()
            item.copyTo(target, overwrite = true)
        }
    }
}

fun writeText(file: File, content: String) {
    file.parentFile.mkdirs()
    file.writeText(content, Charsets.UTF_8)
}

val prepareAnivexaRuntime = tasks.register("prepareAnivexaRuntime") {
    group = "anivexa"
    description = "Stages the bundled nodejs-mobile runtime, server JS and wreq Android binding."
    inputs.property("nodeRuntimeUrl", nodeRuntimeUrl)
    inputs.property("nodeRuntimeSha256", nodeRuntimeSha256)
    inputs.property("wreqBindingUrl", wreqBindingUrl)
    inputs.property("wreqBindingSha256", wreqBindingSha256)
    inputs.file(repoRoot.resolve("package-lock.json"))
    inputs.files(
        listOf(
            "server.js",
            "index.js",
            "player.html",
            "scores.json",
            "package.json",
        ).map { repoRoot.resolve(it) } +
            listOf("core", "providers", "extractors", "api").map { repoRoot.resolve(it) } +
            fileTree(repoRoot.resolve("docs")) {
                exclude("frontend-reference/**")
            },
    )
    outputs.dir(generatedRuntimeDir)

    doLast {
        if (generatedRuntimeDir.exists()) generatedRuntimeDir.deleteRecursively()
        val jniDir = File(generatedJniLibsDir, "arm64-v8a")
        jniDir.mkdirs()

        val nodeZip = File(runtimeCacheDir, "nodejs-mobile-v$nodeRuntimeVersion-android.zip")
        ensureCachedFile(nodeRuntimeUrl, nodeZip, nodeRuntimeSha256)
        ZipFile(nodeZip).use { zip ->
            val entry = zip.getEntry("bin/arm64-v8a/libnode.so")
                ?: throw GradleException("nodejs-mobile archive has no arm64-v8a libnode.so")
            zip.getInputStream(entry).use { input ->
                FileOutputStream(File(jniDir, "libnode.so")).use { output ->
                    input.copyTo(output)
                }
            }
        }

        val wreqTgz = File(runtimeCacheDir, "binding-android-arm64-3.2.0.tgz")
        ensureCachedFile(wreqBindingUrl, wreqTgz, wreqBindingSha256)
        val wreqExtract = File(runtimeCacheDir, "wreq-android-extracted")
        if (wreqExtract.exists()) wreqExtract.deleteRecursively()
        extractTarGz(wreqTgz, wreqExtract)
        val wreqNode = File(wreqExtract, "package/wreq-js.android-arm64.node")
        if (!wreqNode.isFile) {
            throw GradleException("wreq Android binding archive is missing its .node file")
        }
        wreqNode.copyTo(File(jniDir, "libwreq_js_android_arm64.so"), overwrite = true)

        val serverDir = File(generatedAssetsDir, "anivexa-server")
        serverDir.mkdirs()
        for (name in listOf("server.js", "index.js", "player.html", "scores.json", "package.json")) {
            val source = repoRoot.resolve(name)
            if (!source.isFile) throw GradleException("Missing server runtime file: $source")
            source.copyTo(File(serverDir, name), overwrite = true)
        }
        for (dir in listOf("core", "providers", "extractors", "api")) {
            copyTree(repoRoot.resolve(dir), File(serverDir, dir)) { relative ->
                relative == ".cache" || relative.startsWith(".cache/")
            }
        }
        copyTree(repoRoot.resolve("docs"), File(serverDir, "docs")) { relative ->
            relative == "frontend-reference" || relative.startsWith("frontend-reference/")
        }

        val nodeModulesDir = File(serverDir, "node_modules")
        val lock = JsonSlurper().parse(repoRoot.resolve("package-lock.json")) as Map<*, *>
        val packages = lock["packages"] as? Map<*, *>
            ?: throw GradleException("package-lock.json has no packages map")
        for (packageName in runtimeNpmPackages) {
            val entry = packages["node_modules/$packageName"] as? Map<*, *>
                ?: throw GradleException("package-lock.json is missing $packageName")
            val resolved = entry["resolved"] as? String
                ?: throw GradleException("package-lock.json has no tarball URL for $packageName")
            val integrity = entry["integrity"] as? String
                ?: throw GradleException("package-lock.json has no integrity for $packageName")
            val version = entry["version"] as? String ?: "unknown"
            val tgz = File(runtimeCacheDir, "npm/${packageName.replace('/', '-')}-$version.tgz")
            val cachedValid =
                tgz.isFile && "sha512-${sha512Base64Of(tgz)}" == integrity
            if (!cachedValid) {
                downloadToFile(resolved, tgz)
                val actual = "sha512-${sha512Base64Of(tgz)}"
                if (actual != integrity) {
                    tgz.delete()
                    throw GradleException(
                        "Integrity mismatch for $packageName (expected $integrity, got $actual)",
                    )
                }
            }
            val extracted = File(runtimeCacheDir, "npm-extracted/${packageName.replace('/', '-')}-$version")
            if (extracted.exists()) extracted.deleteRecursively()
            extractTarGz(tgz, extracted)
            val packageDir = File(extracted, "package")
            if (!packageDir.isDirectory) {
                throw GradleException("Extracted npm package $packageName has no package/ folder")
            }
            copyTree(packageDir, File(nodeModulesDir, packageName))
        }

        // wreq-js resolves @wreq-js/binding-android-arm64 through require().
        // Replace the native package with a shim that dlopens the binding from
        // the app's read-only nativeLibraryDir, which Android 10+ permits.
        val wreqShimDir = File(nodeModulesDir, "@wreq-js/binding-android-arm64")
        writeText(
            File(wreqShimDir, "package.json"),
            """
            {
              "name": "@wreq-js/binding-android-arm64",
              "version": "3.2.0",
              "main": "index.js"
            }
            """.trimIndent() + "\n",
        )
        writeText(
            File(wreqShimDir, "index.js"),
            """
            'use strict';
            const path = require('node:path');
            const nativeDir = process.env.ANIVEXA_NATIVE_LIB_DIR;
            if (!nativeDir) {
              throw new Error('ANIVEXA_NATIVE_LIB_DIR is not set');
            }
            process.dlopen(module, path.join(nativeDir, 'libwreq_js_android_arm64.so'));
            """.trimIndent() + "\n",
        )
    }
}

val generatedJniLibs = File(generatedJniLibsDir, "arm64-v8a")

android {
    namespace = "com.animewatcher.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.animewatcher.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        ndk {
            abiFilters += listOf("arm64-v8a")
        }
        externalNativeBuild {
            cmake {
                arguments += listOf(
                    "-DANDROID_STL=c++_shared",
                    "-DANIVEXA_JNI_LIBS_DIR=${generatedJniLibsDir.absolutePath}",
                )
                cppFlags += listOf("-fexceptions", "-frtti")
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    packaging {
        jniLibs {
            // Compress/extract bundled native libs; stores libnode.so (~62 MB)
            // compressed in the APK instead of an uncompressed ~150 MB payload.
            useLegacyPackaging = true
        }
    }

    sourceSets {
        getByName("main") {
            jniLibs.srcDir(generatedJniLibsDir)
            assets.srcDir(generatedAssetsDir)
        }
    }

    signingConfigs {
        create("release") {
            if (hasReleaseKeystore) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = rootProject.file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // Keep every plugin class reachable; the app relies on reflection
            // inside media_kit, webview and the Supabase client.
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

tasks.named("preBuild") {
    dependsOn(prepareAnivexaRuntime)
}

tasks.configureEach {
    if (name.startsWith("configureCMake") ||
        name.startsWith("buildCMake") ||
        name.startsWith("externalNativeBuild") ||
        (name.startsWith("merge") && name.endsWith("Assets")) ||
        (name.startsWith("merge") && name.endsWith("JniLibFolders")) ||
        (name.startsWith("merge") && name.endsWith("NativeLibs"))
    ) {
        dependsOn(prepareAnivexaRuntime)
    }
}
