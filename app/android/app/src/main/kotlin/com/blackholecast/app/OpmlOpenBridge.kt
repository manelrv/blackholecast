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
    // OPML and audio have their own queue: a slow copy of a large audio file
    // never delays an OPML open.
    private val opmlWorker = Executors.newSingleThreadExecutor()
    private val audioWorker = Executors.newSingleThreadExecutor()

    /** Sender types that are an OPML file; see [read]. */
    private val opmlTypes = setOf("text/x-opml", "text/opml", "application/xml", "text/xml")
    private val audioContainerTypes = setOf("application/ogg", "application/x-ogg")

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

    private enum class Route { OPML, AUDIO, UNDECIDED }

    /**
     * What the intent itself says, with no provider call. The sender's MIME
     * type is what the intent filters matched, so it decides first: an OPML
     * type is OPML even if the provider reports another type or name, and an
     * audio type is audio. A generic or missing type is OPML when the URI path
     * ends in `.opml` (the second OPML filter), else undecided.
     */
    private fun routeBySender(senderType: String?, uri: Uri): Route {
        val type = senderType?.lowercase()
        if (type in opmlTypes) return Route.OPML
        if (type != null && (type.startsWith("audio/") || type in audioContainerTypes)) return Route.AUDIO
        if (uri.lastPathSegment?.lowercase()?.endsWith(".opml") == true) return Route.OPML
        return Route.UNDECIDED
    }

    /**
     * Reads [uri] off the main thread and sends or queues the result. OPML and
     * audio have their own queue, so a slow copy of a large audio file never
     * delays an OPML open; audio is copied one file at a time (a share of
     * several large files does not copy them all at once). [senderType] is the
     * MIME type of the intent (see [routeBySender]); only when it does not
     * decide, the provider's name and type do, and anything that is not OPML is
     * audio for Dart to accept or refuse.
     */
    fun open(context: Context, uri: Uri, senderType: String?) {
        val app = context.applicationContext
        val resolver = app.contentResolver
        fun audio() = audioWorker.execute {
            val name = AudioIntake.displayName(resolver, uri, "file")
            val file = copyAudio(app, uri, name)
            main.post { deliver(file) }
        }
        fun opml() = opmlWorker.execute {
            val name = AudioIntake.displayName(resolver, uri, "file")
            val file = readOpml(resolver, uri, name)
            main.post { deliver(file) }
        }
        when (routeBySender(senderType, uri)) {
            Route.OPML -> opml()
            Route.AUDIO -> audio()
            Route.UNDECIDED -> opmlWorker.execute {
                // Only a quick provider query here; the copy goes to the audio queue.
                val name = AudioIntake.displayName(resolver, uri, "file")
                val providerType = try { resolver.getType(uri)?.lowercase() } catch (e: Exception) { null }
                if (name.lowercase().endsWith(".opml") || providerType in opmlTypes) {
                    val file = readOpml(resolver, uri, name)
                    main.post { deliver(file) }
                } else {
                    audio()
                }
            }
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
        } catch (e: AudioIntake.TooLargeException) {
            mapOf("name" to name, "audio" to true, "error" to "tooLarge")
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
