package com.smelnikowww.notes

import android.os.Bundle
import android.view.WindowManager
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
}
