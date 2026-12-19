package com.smelnikowww.notes

import android.net.Uri
import android.os.Bundle
import android.view.WindowManager
import androidx.documentfile.provider.DocumentFile
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val nativeExecutor = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val gitBridge = GitBridge()
        MethodChannel(messenger, "notes/git").setMethodCallHandler { call, result ->
            gitBridge.handle(call, result)
        }
        MethodChannel(messenger, "notes/fs").setMethodCallHandler { call, result ->
            if (call.method != "materializeDirectory") {
                result.error("unsupported", "Unknown fs method: ${call.method}", null)
                return@setMethodCallHandler
            }
            val uriString = (call.arguments as? Map<*, *>)?.get("uri") as? String
            if (uriString == null) {
                result.error("invalidUri", "Missing uri", null)
                return@setMethodCallHandler
            }
            nativeExecutor.execute {
                try {
                    val path = materializeSafDirectory(uriString)
                    runOnUiThread { result.success(path) }
                } catch (t: Throwable) {
                    runOnUiThread {
                        result.error("copyFailed", t.message ?: "Could not copy directory", null)
                    }
                }
            }
        }
        MethodChannel(messenger, "notes/7z").setMethodCallHandler { call, result ->
            if (call.method != "execute") {
                result.error("commandFailed", "Unknown 7z method: ${call.method}", null)
                return@setMethodCallHandler
            }
            val argsMap = (call.arguments as? Map<*, *>)?.entries
                ?.associate { it.key.toString() to it.value } ?: emptyMap()
            val rawArgs = (argsMap["args"] as? List<*>)?.map { it.toString() }?.toTypedArray()
                ?: emptyArray()
            val password = argsMap["password"] as? String
            val workDir = argsMap["workingDirectory"] as? String
            nativeExecutor.execute {
                try {
                    val output = SevenZipNative.execute(rawArgs, password, workDir)
                    runOnUiThread { result.success(output.toList()) }
                } catch (t: Throwable) {
                    runOnUiThread {
                        result.error("commandFailed", t.message ?: "Native 7z error", null)
                    }
                }
            }
        }
    }

    private fun materializeSafDirectory(uriString: String): String {
        val treeUri = Uri.parse(uriString)
        val root = DocumentFile.fromTreeUri(applicationContext, treeUri)
            ?: throw IllegalStateException("Не удалось открыть выбранную папку")
        val safeRootName = sanitizeName(root.name ?: "folder")
        val outputDir = File(
            cacheDir,
            "picked_folders/${System.currentTimeMillis()}/$safeRootName"
        )
        outputDir.mkdirs()
        copyDocumentFile(root, outputDir)
        return outputDir.absolutePath
    }

    private fun copyDocumentFile(source: DocumentFile, target: File) {
        if (source.isDirectory) {
            target.mkdirs()
            for (child in source.listFiles()) {
                val name = sanitizeName(child.name ?: "file")
                copyDocumentFile(child, File(target, name))
            }
            return
        }
        val input = contentResolver.openInputStream(source.uri)
            ?: throw IllegalStateException("Не удалось прочитать файл ${source.name}")
        input.use { stream ->
            target.outputStream().use { output -> stream.copyTo(output) }
        }
    }

    private fun sanitizeName(name: String): String {
        val cleaned = name.replace(Regex("[\\/:*?\"<>|]"), "_").trim()
        return cleaned.ifEmpty { "file" }
    }
}
