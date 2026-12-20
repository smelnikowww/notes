package com.smelnikowww.notes

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.WindowManager
import androidx.core.content.FileProvider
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
            val args = (call.arguments as? Map<*, *>)?.entries
                ?.associate { it.key.toString() to it.value } ?: emptyMap()
            if (call.method == "openFile") {
                val path = args["path"] as? String
                val mimeType = args["mimeType"] as? String ?: "application/octet-stream"
                if (path == null) {
                    result.error("invalidPath", "Missing path", null)
                    return@setMethodCallHandler
                }
                openPreviewFile(path, mimeType, result)
                return@setMethodCallHandler
            }
            val uriString = args["uri"] as? String
            if (uriString == null) {
                result.error("invalidUri", "Missing uri", null)
                return@setMethodCallHandler
            }
            nativeExecutor.execute {
                try {
                    val value: Any? = when (call.method) {
                        "materializeDirectory" -> materializeSafDirectory(uriString)
                        "findConflicts" -> {
                            val paths = (args["paths"] as? List<*>)?.map { it.toString() } ?: emptyList()
                            findTreeConflicts(uriString, paths)
                        }
                        "copyDirectoryToTree" -> {
                            val sourcePath = args["sourcePath"] as? String
                                ?: throw IllegalArgumentException("Missing sourcePath")
                            val policy = args["policy"] as? String ?: "overwrite"
                            copyDirectoryToTree(uriString, File(sourcePath), policy)
                        }
                        else -> throw IllegalArgumentException("Unknown fs method: ${call.method}")
                    }
                    runOnUiThread { result.success(value) }
                } catch (t: Throwable) {
                    runOnUiThread {
                        result.error("fsError", t.message ?: "FS operation failed", null)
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

    private fun openPreviewFile(path: String, mimeType: String, result: MethodChannel.Result) {
        nativeExecutor.execute {
            try {
                val source = File(path)
                if (!source.exists()) {
                    throw IllegalStateException("Файл вложения не найден")
                }
                val previewDir = File(cacheDir, "preview")
                previewDir.mkdirs()
                val safeName = sanitizeName(source.name)
                val target = File(previewDir, safeName)
                source.copyTo(target, overwrite = true)
                val uri = FileProvider.getUriForFile(
                    applicationContext,
                    "$packageName.fileprovider",
                    target
                )
                val intent = Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, mimeType)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                runOnUiThread {
                    try {
                        startActivity(intent)
                        result.success(true)
                    } catch (e: ActivityNotFoundException) {
                        result.error("openFailed", "На устройстве нет приложения для просмотра этого файла.", null)
                    } catch (t: Throwable) {
                        result.error("openFailed", t.message ?: "Не удалось открыть файл", null)
                    }
                }
            } catch (t: Throwable) {
                runOnUiThread {
                    result.error("fsError", t.message ?: "FS operation failed", null)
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

    private fun treeRoot(uriString: String): DocumentFile {
        val treeUri = Uri.parse(uriString)
        return DocumentFile.fromTreeUri(applicationContext, treeUri)
            ?: throw IllegalStateException("Не удалось открыть выбранную папку")
    }

    private fun findTreeConflicts(uriString: String, paths: List<String>): List<String> {
        val root = treeRoot(uriString)
        val conflicts = ArrayList<String>()
        for (path in paths) {
            val parts = path.replace('\\', '/').split('/').filter { it.isNotEmpty() }
            if (parts.isEmpty()) continue
            var current: DocumentFile? = root
            for (index in parts.indices) {
                if (current == null || !current.isDirectory) {
                    current = null
                    break
                }
                current = current.findFile(parts[index])
            }
            if (current != null) {
                conflicts.add(path)
            }
        }
        return conflicts
    }

    private fun copyDirectoryToTree(
        uriString: String,
        sourceDir: File,
        policy: String
    ): Map<String, Any> {
        val root = treeRoot(uriString)
        var written = 0
        var renamed = 0
        var overwritten = 0
        fun copyContents(dir: File, parent: DocumentFile) {
            val children = dir.listFiles()?.sortedBy { it.name } ?: emptyList()
            for (child in children) {
                val originalName = child.name
                var targetName = originalName
                var existing = parent.findFile(targetName)
                if (existing != null) {
                    if (child.isDirectory && existing.isDirectory) {
                        copyContents(child, existing)
                        continue
                    }
                    if (policy == "rename") {
                        targetName = uniqueChildName(parent, originalName, child.isDirectory)
                        existing = null
                        renamed++
                    } else {
                        if (!existing.delete()) {
                            throw IllegalStateException("Не удалось перезаписать ${ existing.name }")
                        }
                        existing = null
                        overwritten++
                    }
                }
                if (child.isDirectory) {
                    val newDir = parent.createDirectory(targetName)
                        ?: throw IllegalStateException("Не удалось создать папку $targetName")
                    copyContents(child, newDir)
                } else {
                    val mime = mimeTypeFor(targetName)
                    val newFile = parent.createFile(mime, targetName)
                        ?: throw IllegalStateException("Не удалось создать файл $targetName")
                    val input = child.inputStream()
                    val output = contentResolver.openOutputStream(newFile.uri)
                        ?: throw IllegalStateException("Не удалось открыть $targetName для записи")
                    input.use { i -> output.use { o -> i.copyTo(o) } }
                    written++
                }
            }
        }
        copyContents(sourceDir, root)
        return mapOf(
            "writtenFiles" to written,
            "renamed" to renamed,
            "overwritten" to overwritten
        )
    }

    private fun uniqueChildName(parent: DocumentFile, desired: String, isDirectory: Boolean): String {
        val dot = if (isDirectory) -1 else desired.lastIndexOf('.')
        val stem = if (dot > 0) desired.substring(0, dot) else desired
        val ext = if (dot > 0) desired.substring(dot) else ""
        var counter = 2
        while (true) {
            val candidate = "$stem ($counter)$ext"
            if (parent.findFile(candidate) == null) {
                return candidate
            }
            counter++
        }
    }

    private fun mimeTypeFor(name: String): String {
        val dot = name.lastIndexOf('.')
        if (dot <= 0 || dot == name.length - 1) return "application/octet-stream"
        val ext = name.substring(dot + 1).lowercase()
        return android.webkit.MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(ext) ?: "application/octet-stream"
    }
}
