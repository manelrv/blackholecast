package com.blackholecast.app

import android.os.StatFs
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
    }
}
