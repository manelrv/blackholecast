package com.blackholecast.app

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * Carries a share link the app was opened with to Dart
 * (lib/data/share/incoming_share_source.dart): an App Link
 * `https://share.blackholecast.com/<code>` or the fallback
 * `blackholecast://share/<code>` (see ShareLinkRouting and the manifest).
 *
 * One method channel, `blackholecast/share_open`, like OpmlOpenBridge:
 * - native -> Dart `open(url)`: a link arrived while Dart listens.
 * - Dart -> native `takePending`: returns (and clears) the links that arrived
 *   before Dart was ready and marks Dart as listening.
 *
 * The state is bound to the Flutter engine, as in OpmlOpenBridge: a new
 * Activity on the same engine keeps "Dart is ready"; a different engine starts
 * not ready, and what is pending waits for its `takePending`. Main thread only.
 */
object ShareOpenBridge {
    private var engine: WeakReference<FlutterEngine>? = null
    private var channel: MethodChannel? = null
    private var dartReady = false
    private val pending = mutableListOf<String>()

    /** Called from configureFlutterEngine, on every Activity (re)creation. */
    fun attach(flutterEngine: FlutterEngine) {
        if (engine?.get() !== flutterEngine) {
            engine = WeakReference(flutterEngine)
            dartReady = false
        }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "blackholecast/share_open")
            .also { channel ->
                channel.setMethodCallHandler { call, result ->
                    if (call.method != "takePending") {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                    dartReady = true
                    val urls = pending.toList()
                    pending.clear()
                    result.success(urls)
                }
            }
    }

    /** Sends [url] now, or keeps it until Dart asks. */
    fun open(url: String) {
        val channel = channel
        if (dartReady && channel != null) {
            channel.invokeMethod("open", url)
        } else {
            pending.add(url)
        }
    }
}
