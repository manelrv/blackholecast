package com.blackholecast.app

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

/**
 * Carries a file the user opened with the app, or shared to it, to Dart
 * (lib/data/opml/incoming_opml_source.dart): an .opml file as bytes, an audio
 * file (T5) as a scratch copy (see AudioIntake).
 *
 * One method channel, `blackholecast/opml_open`:
 * - native -> Dart `open({name, bytes})` or `open({name, error})`, with
 *   `error` `tooLarge` or `unreadable`: a file arrived while Dart listens.
 *   An audio file arrives as `{name, audio: true, path}` or `{name, audio:
 *   true, error: "unreadable"}`.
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
    private val worker = Executors.newSingleThreadExecutor()

    /** Types and names that are an OPML file; anything else is audio for Dart to accept or refuse. */
    private val opmlTypes = setOf("text/x-opml", "text/opml", "application/xml", "text/xml")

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

    /**
     * Reads [uri] off the main thread, one file at a time (a share of several
     * large files does not copy them all at once), then sends or queues the
     * result.
     */
    fun open(context: Context, uri: Uri) {
        val app = context.applicationContext
        worker.execute {
            val file = read(app, uri)
            main.post { deliver(file) }
        }
    }

    private fun deliver(file: Map<String, Any>) {
        val channel = channel
        if (dartReady && channel != null) {
            channel.invokeMethod("open", file)
        } else {
            pending.add(file)
        }
    }

    private fun read(context: Context, uri: Uri): Map<String, Any> {
        val resolver = context.contentResolver
        val name = AudioIntake.displayName(resolver, uri, "file")
        val type = try {
            resolver.getType(uri)?.lowercase()
        } catch (e: Exception) {
            null
        }
        val opml = type in opmlTypes || name.lowercase().endsWith(".opml")
        return if (opml) readOpml(resolver, uri, name) else copyAudio(context, uri, name)
    }

    /**
     * Audio comes from other apps, so the URI is checked: only content://
     * (a file:// URI could name the app's own private files). Whether it is
     * audio is for Dart to decide, by name and content.
     */
    private fun copyAudio(context: Context, uri: Uri, name: String): Map<String, Any> {
        val unreadable = mapOf("name" to name, "audio" to true, "error" to "unreadable")
        if (uri.scheme != ContentResolver.SCHEME_CONTENT) return unreadable
        return try {
            mapOf("name" to name, "audio" to true, "path" to AudioIntake.copy(context, uri).path)
        } catch (e: Exception) {
            unreadable
        }
    }

    private fun readOpml(resolver: ContentResolver, uri: Uri, name: String): Map<String, Any> {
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
