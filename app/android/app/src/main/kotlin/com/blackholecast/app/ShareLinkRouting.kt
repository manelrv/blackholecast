package com.blackholecast.app

import java.net.URI

/**
 * Which intents are share links (S8 of `odd/tasks/share-links.md`): the pure
 * rule, free of Android types so it is unit tested on the JVM
 * (src/test/.../ShareLinkRoutingTest.kt). Only the scheme and host are
 * checked here; Dart validates the code (`parseShareLink`).
 */
object ShareLinkRouting {
    /** Must equal `shareHost` in lib/domain/share_link.dart. */
    private const val HOST = "share.blackholecast.com"

    /** The URL of a VIEW intent that is a share link, else null. */
    fun accept(action: String?, url: String?): String? {
        if (action != "android.intent.action.VIEW" || url == null) return null
        val uri = try { URI(url.trim()) } catch (e: Exception) { return null }
        if (uri.userInfo != null) return null
        val host = uri.host?.lowercase()
        val ours = when (uri.scheme?.lowercase()) {
            "https" -> host == HOST
            "blackholecast" -> host == "share"
            else -> false
        }
        return if (ours) url else null
    }
}
