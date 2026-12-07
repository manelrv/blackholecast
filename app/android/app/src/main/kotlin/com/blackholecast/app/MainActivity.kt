package com.blackholecast.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.os.StatFs
import android.provider.OpenableColumns
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

class MainActivity : AudioServiceActivity() {
    // `blackholecast/opml_open` (lib/data/opml/incoming_opml_source.dart):
    // native -> Dart `open({name, bytes})` or `open({name, error})`, with
    // `error` `tooLarge` or `unreadable`; Dart -> native `takePending` returns
    // (and clears) the files that arrived before Dart was ready and marks Dart
    // as listening. Touched on the main thread only.
    private var opmlChannel: MethodChannel? = null
    private var opmlDartReady = false
    private val opmlPending = mutableListOf<Map<String, Any>>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A restored activity gets its old intent again: the file was
        // already handled.
        if (savedInstanceState == null) handleOpenedFile(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleOpenedFile(intent)
    }

    private fun handleOpenedFile(intent: Intent?) {
        if (intent == null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val uri: Uri? = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
                }
            else -> null
        }
        if (uri == null) return
        // The read may be slow (a cloud provider): off the main thread.
        Thread {
            val file = readOpenedFile(uri)
            runOnUiThread { deliverOpenedFile(file) }
        }.start()
    }

    private fun deliverOpenedFile(file: Map<String, Any>) {
        val channel = opmlChannel
        if (opmlDartReady && channel != null) {
            channel.invokeMethod("open", file)
        } else {
            opmlPending.add(file)
        }
    }

    private fun readOpenedFile(uri: Uri): Map<String, Any> {
        // The same limit as `opmlMaxBytes` in lib/data/opml/opml_parser.dart.
        val maxBytes = 5 * 1024 * 1024
        var name = uri.lastPathSegment ?: "file.opml"
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) cursor.getString(0)?.let { name = it }
                }
        } catch (e: Exception) {
            // The name is only informative.
        }
        return try {
            contentResolver.openInputStream(uri)?.use { input ->
                val out = ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    out.write(buffer, 0, n)
                    if (out.size() > maxBytes) {
                        return mapOf("name" to name, "error" to "tooLarge")
                    }
                }
                mapOf("name" to name, "bytes" to out.toByteArray())
            } ?: mapOf("name" to name, "error" to "unreadable")
        } catch (e: Exception) {
            mapOf("name" to name, "error" to "unreadable")
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        opmlChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "blackholecast/opml_open")
            .also { channel ->
                channel.setMethodCallHandler { call, result ->
                    if (call.method != "takePending") {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                    opmlDartReady = true
                    val files = opmlPending.toList()
                    opmlPending.clear()
                    result.success(files)
                }
            }
        // Free space for the on-device transcription models
        // (lib/data/transcription/device_storage.dart). Backup exclusion on
        // Android is in the backup rules XML, not here.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "blackholecast/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "freeSpace" -> {
                        val path = call.arguments as? String
                        if (path == null) {
                            result.error("bad_args", "path expected", null)
                            return@setMethodCallHandler
                        }
                        // The directory may not exist yet: ask its nearest parent.
                        var dir: File? = File(path)
                        while (dir != null && !dir.exists()) dir = dir.parentFile
                        if (dir == null) {
                            result.success(null)
                        } else {
                            try {
                                result.success(StatFs(dir.path).availableBytes)
                            } catch (e: IllegalArgumentException) {
                                result.success(null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // Thermal state for pausing an on-device transcription job
        // (lib/data/transcription/platform_thermal_monitor.dart): 0 nominal,
        // 1 fair, 2 serious, 3 critical, -1 unknown (before API 29).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "blackholecast/thermal")
            .setMethodCallHandler { call, result ->
                if (call.method != "thermalState") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    result.success(-1)
                    return@setMethodCallHandler
                }
                val power = getSystemService(Context.POWER_SERVICE) as? PowerManager
                if (power == null) {
                    result.success(-1)
                    return@setMethodCallHandler
                }
                // NONE, LIGHT -> nominal; MODERATE -> fair; SEVERE -> serious;
                // CRITICAL, EMERGENCY, SHUTDOWN -> critical.
                result.success(
                    when (power.currentThermalStatus) {
                        PowerManager.THERMAL_STATUS_NONE, PowerManager.THERMAL_STATUS_LIGHT -> 0
                        PowerManager.THERMAL_STATUS_MODERATE -> 1
                        PowerManager.THERMAL_STATUS_SEVERE -> 2
                        else -> 3
                    }
                )
            }
    }
}
