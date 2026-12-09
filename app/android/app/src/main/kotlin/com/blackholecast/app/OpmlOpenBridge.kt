package com.blackholecast.app

import android.content.ContentResolver
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.lang.ref.WeakReference

/**
 * Carries an .opml file the user opened with the app to Dart
 * (lib/data/opml/incoming_opml_source.dart).
 *
 * One method channel, `blackholecast/opml_open`:
 * - native -> Dart `open({name, bytes})` or `open({name, error})`, with
 *   `error` `tooLarge` or `unreadable`: a file arrived while Dart listens.
 * - Dart -> native `takePending`: returns (and clears) the files that arrived
 *   before Dart was ready and marks Dart as listening.
 *
 * The state lives here, not in MainActivity, and is bound to the Flutter
 * engine: audio_service keeps the engine (and Dart) alive when MainActivity is
 * destroyed and recreated, and Dart asks `takePending` only once per Dart
 * isolate. A new Activity on the same engine therefore keeps "Dart is ready";
 * a different engine (a fresh Dart) starts not ready, and what is pending
 * waits for its `takePending`. Main thread only.
 */
object OpmlOpenBridge {
    /** The same limit as `opmlMaxBytes` in lib/data/opml/opml_parser.dart. */
    private const val MAX_BYTES = 20 * 1024 * 1024

    private var engine: WeakReference<FlutterEngine>? = null
    private var channel: MethodChannel? = null
    private var dartReady = false
    private val pending = mutableListOf<Map<String, Any>>()
    private val main = Handler(Looper.getMainLooper())

    /** Called from configureFlutterEngine, on every Activity (re)creation. */
    fun attach(flutterEngine: FlutterEngine) {
        if (engine?.get() !== flutterEngine) {
            engine = WeakReference(flutterEngine)
            dartReady = false
        }
        // Re-registering on the same messenger replaces the handler; the state
        // above is untouched.
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "blackholecast/opml_open")
            .also { channel ->
                channel.setMethodCallHandler { call, result ->
                    if (call.method != "takePending") {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                    dartReady = true
                    val files = pending.toList()
                    pending.clear()
                    result.success(files)
                }
            }
    }

    /** Reads [uri] off the main thread, then sends or queues the result. */
    fun open(resolver: ContentResolver, uri: Uri) {
        // The read may be slow (a cloud provider).
        Thread {
            val file = read(resolver, uri)
            main.post { deliver(file) }
        }.start()
    }

    private fun deliver(file: Map<String, Any>) {
        val channel = channel
        if (dartReady && channel != null) {
            channel.invokeMethod("open", file)
        } else {
            pending.add(file)
        }
    }

    private fun read(resolver: ContentResolver, uri: Uri): Map<String, Any> {
        var name = uri.lastPathSegment ?: "file.opml"
        try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) cursor.getString(0)?.let { name = it }
                }
        } catch (e: Exception) {
            // The name is only informative.
        }
        return try {
            resolver.openInputStream(uri)?.use { input ->
                val out = ByteArrayOutputStream()
                val buffer = ByteArray(8192)
                while (true) {
                    val n = input.read(buffer)
                    if (n < 0) break
                    out.write(buffer, 0, n)
                    if (out.size() > MAX_BYTES) {
                        return mapOf("name" to name, "error" to "tooLarge")
                    }
                }
                mapOf("name" to name, "bytes" to out.toByteArray())
            } ?: mapOf("name" to name, "error" to "unreadable")
        } catch (e: Exception) {
            mapOf("name" to name, "error" to "unreadable")
        }
    }
}
