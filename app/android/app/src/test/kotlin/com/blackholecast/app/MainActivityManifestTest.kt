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

    private companion object {
        const val NS = "http://schemas.android.com/apk/res/android"
    }
}
