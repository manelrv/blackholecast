package com.blackholecast.app

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Test
import org.w3c.dom.Element

/**
 * MainActivity shares one cached Flutter engine (audio_service). A second
 * instance (a share or "Open with" from another app's task, a launcher tap
 * after it) evicts the first from the engine and the app shows a white
 * screen. singleTask keeps one instance: every VIEW, SEND, launcher and
 * notification intent reaches it through onNewIntent.
 */
class MainActivityManifestTest {
    private fun mainActivity(): Element {
        val manifest = File("src/main/AndroidManifest.xml")
        val doc = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
            .newDocumentBuilder().parse(manifest)
        val activities = doc.getElementsByTagName("activity")
        for (i in 0 until activities.length) {
            val a = activities.item(i) as Element
            if (a.getAttributeNS(NS, "name") == ".MainActivity") return a
        }
        throw AssertionError("MainActivity not declared")
    }

    @Test
    fun mainActivityIsSingleTaskSoThereIsOneInstanceOnTheEngine() {
        assertEquals("singleTask", mainActivity().getAttributeNS(NS, "launchMode"))
    }

    private class Filter(val autoVerify: String, val actions: Set<String>, val categories: Set<String>, val data: List<Map<String, String>>)

    private fun filters(): List<Filter> {
        val nodes = mainActivity().getElementsByTagName("intent-filter")
        return (0 until nodes.length).map { i ->
            val f = nodes.item(i) as Element
            fun names(tag: String) = f.getElementsByTagName(tag).let { l ->
                (0 until l.length).map { (l.item(it) as Element).getAttributeNS(NS, "name") }.toSet()
            }
            val data = f.getElementsByTagName("data").let { l ->
                (0 until l.length).map { idx ->
                    val d = l.item(idx) as Element
                    listOf("scheme", "host", "path", "pathPrefix", "pathPattern", "mimeType")
                        .filter { d.hasAttributeNS(NS, it) }
                        .associateWith { d.getAttributeNS(NS, it) }
                }
            }
            Filter(f.getAttributeNS(NS, "autoVerify"), names("action"), names("category"), data)
        }
    }

    /** S8 of share-links: App Links for the share host, verified by assetlinks.json. */
    @Test
    fun shareHostHttpsLinksOpenTheAppAndAreAutoVerified() {
        val matching = filters().filter { f ->
            f.data.any { it["scheme"] == "https" && it["host"] == "share.blackholecast.com" }
        }
        assertEquals(1, matching.size)
        val f = matching.single()
        assertEquals("true", f.autoVerify)
        assertEquals(setOf("android.intent.action.VIEW"), f.actions)
        assertEquals(
            setOf("android.intent.category.DEFAULT", "android.intent.category.BROWSABLE"),
            f.categories,
        )
        // Only that scheme and host: no other scheme or host on the filter.
        assertEquals(listOf(mapOf("scheme" to "https", "host" to "share.blackholecast.com")), f.data)
    }

    /** The fallback of the share page's "Open in BlackholeCast" button. */
    @Test
    fun customSchemeShareLinksOpenTheApp() {
        val matching = filters().filter { f -> f.data.any { it["scheme"] == "blackholecast" } }
        assertEquals(1, matching.size)
        val f = matching.single()
        assertEquals(setOf("android.intent.action.VIEW"), f.actions)
        assertEquals(
            setOf("android.intent.category.DEFAULT", "android.intent.category.BROWSABLE"),
            f.categories,
        )
        assertEquals(listOf(mapOf("scheme" to "blackholecast", "host" to "share")), f.data)
    }

    /** Flutter deep linking stays off: share links reach Dart through the channel, not the router. */
    @Test
    fun flutterDeepLinkingStaysOff() {
        val metas = mainActivity().getElementsByTagName("meta-data")
        val value = (0 until metas.length).map { metas.item(it) as Element }
            .first { it.getAttributeNS(NS, "name") == "flutter_deeplinking_enabled" }
            .getAttributeNS(NS, "value")
        assertEquals("false", value)
    }

    private companion object {
        const val NS = "http://schemas.android.com/apk/res/android"
    }
}
