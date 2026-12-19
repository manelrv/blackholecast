package com.blackholecast.app

/**
 * Where a file that arrived with an intent goes (OpmlOpenBridge): the pure
 * rules, free of Android types so they are unit tested on the JVM
 * (src/test/.../IncomingRoutingTest.kt).
 *
 * The sender's MIME type is what the intent filters matched, so it decides
 * first: an OPML type is OPML even if the provider reports another type or
 * name, and an audio type is audio. A generic or missing type is OPML when the
 * URI path ends in `.opml` (the second OPML filter); otherwise [bySender] gives
 * no answer and the provider's name and type are asked ([byProvider]).
 * Anything that is not OPML is audio, for Dart to accept or refuse by name and
 * content. Audio is never read from a `file:` URI (it could name the app's own
 * files), and a video type (the filters do not offer the app for videos) is
 * refused.
 */
object IncomingRouting {
    enum class Route { OPML, AUDIO, REFUSE }

    private val opmlTypes = setOf("text/x-opml", "text/opml", "application/xml", "text/xml")
    private val audioContainerTypes = setOf("application/ogg", "application/x-ogg")

    /**
     * The route the intent alone gives, or null when the provider must be asked.
     * [view] is ACTION_VIEW (the path of a shared stream is opaque and says nothing).
     */
    fun bySender(senderType: String?, scheme: String?, lastPathSegment: String?, view: Boolean): Route? {
        val type = senderType?.lowercase()
        val opmlPath = lastPathSegment?.lowercase()?.endsWith(".opml") == true
        val route = when {
            // Parity with the legacy `*/*` + `.opml` path filter: a view of an
            // .opml path matched whatever type the sender put on the intent.
            view && opmlPath -> Route.OPML
            type in opmlTypes -> Route.OPML
            type != null && type.startsWith("video/") -> Route.REFUSE
            type != null && (type.startsWith("audio/") || type in audioContainerTypes) -> Route.AUDIO
            opmlPath -> Route.OPML
            else -> return null
        }
        return guardScheme(route, scheme)
    }

    /** The route once the provider's display name and type are known. */
    fun byProvider(name: String?, providerType: String?): Route =
        if (name?.lowercase()?.endsWith(".opml") == true || providerType?.lowercase() in opmlTypes) {
            Route.OPML
        } else {
            Route.AUDIO
        }

    /** Audio is only read from `content:`. */
    fun guardScheme(route: Route, scheme: String?): Route =
        if (route == Route.AUDIO && scheme != "content") Route.REFUSE else route

    /** The URIs of EXTRA_STREAM and of the ClipData, each once, in order. */
    fun <T> collect(stream: List<T>, clip: List<T>): List<T> = (stream + clip).distinct()
}
