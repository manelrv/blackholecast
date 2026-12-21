package com.blackholecast.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.os.StatFs
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    private val watchedFolder = WatchedFolderBridge(this)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A restored activity gets its old intent again: the file was
        // already handled.
        if (savedInstanceState == null) handleOpenedFile(intent)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // The folder picker of the watched folder (T7); anything else goes on
        // to the plugins.
        if (watchedFolder.onActivityResult(requestCode, resultCode, data)) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleOpenedFile(intent)
    }

    private fun handleOpenedFile(intent: Intent?) {
        if (intent == null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        // A share link (App Link or blackholecast://share/...) is a route to
        // Dart, not a file: never offered to the file intake below.
        ShareLinkRouting.accept(intent.action, intent.dataString)?.let {
            ShareOpenBridge.open(it)
            return
        }
        val streamed: List<Uri> = when (intent.action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND -> listOfNotNull(streamExtra(intent))
            Intent.ACTION_SEND_MULTIPLE -> streamExtras(intent)
            else -> return
        }
        // Senders may put the files in the EXTRA_STREAM, in the ClipData or in
        // both (some only in the ClipData): each file once.
        for (uri in IncomingRouting.collect(streamed, clipUris(intent))) {
            OpmlOpenBridge.open(this, uri, intent.type, intent.action == Intent.ACTION_VIEW)
        }
    }

    /** The URIs in the intent's ClipData (the grant of a share rides on it). */
    private fun clipUris(intent: Intent): List<Uri> {
        val clip = intent.clipData ?: return emptyList()
        return (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
    }

    private fun streamExtra(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
        }

    private fun streamExtras(intent: Intent): List<Uri> =
        (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
        }) ?: emptyList()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        OpmlOpenBridge.attach(flutterEngine)
        ShareOpenBridge.attach(flutterEngine)
        AudioIntake.purgeStale(this)
        watchedFolder.attach(flutterEngine)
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
