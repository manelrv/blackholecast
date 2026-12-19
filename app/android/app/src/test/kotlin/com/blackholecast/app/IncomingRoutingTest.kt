package com.blackholecast.app

import com.blackholecast.app.IncomingRouting.Route
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class IncomingRoutingTest {
    private fun sender(
        type: String?,
        scheme: String? = "content",
        path: String? = "42",
        view: Boolean = false,
    ) = IncomingRouting.bySender(type, scheme, path, view)

    @Test
    fun opmlSenderTypesAreOpml() {
        for (type in listOf("text/x-opml", "text/opml", "text/xml", "application/xml", "TEXT/X-OPML")) {
            assertEquals(type, Route.OPML, sender(type))
        }
    }

    @Test
    fun opmlSenderTypeStaysOpmlWhateverTheProviderSays() {
        // The sender's type decides first: nothing the provider reports (a
        // generic type, an audio-looking name) is even asked.
        assertEquals(Route.OPML, sender("text/x-opml", path = "song.mp3"))
        assertEquals(Route.OPML, sender("application/xml", path = "42"))
    }

    @Test
    fun audioSenderTypesAreAudio() {
        for (type in listOf("audio/mpeg", "audio/*", "audio/ogg", "AUDIO/FLAC", "application/ogg", "application/x-ogg")) {
            assertEquals(type, Route.AUDIO, sender(type))
        }
    }

    @Test
    fun aSharedAudioTypeWithAnOpmlLookingNameIsStillAudio() {
        // SEND: the path of a stream URI is opaque, the sender's type decides.
        assertEquals(Route.AUDIO, sender("audio/mpeg", path = "notes.opml"))
    }

    @Test
    fun aViewOfAnOpmlPathIsOpmlWhateverTheSenderType() {
        // Parity with the legacy */* + .opml path filter: it matched the path
        // whatever type the sender put on the intent.
        for (type in listOf("audio/mpeg", "application/ogg", "video/mp4", "application/octet-stream", null)) {
            assertEquals("$type", Route.OPML, sender(type, path = "podcasts.opml", view = true))
        }
        assertEquals(Route.AUDIO, sender("audio/mpeg", path = "song.mp3", view = true))
        assertEquals(Route.REFUSE, sender("video/mp4", path = "clip.mp4", view = true))
    }

    @Test
    fun genericOrMissingSenderWithAnOpmlPathIsOpml() {
        for (type in listOf(null, "application/octet-stream", "*/*")) {
            assertEquals("$type", Route.OPML, sender(type, path = "podcasts.OPML"))
            assertEquals("$type", Route.OPML, sender(type, scheme = "file", path = "podcasts.opml"))
        }
    }

    @Test
    fun genericOrMissingSenderWithoutAnOpmlPathIsUndecided() {
        for (type in listOf(null, "application/octet-stream", "*/*")) {
            assertNull("$type", sender(type, path = "42"))
            assertNull("$type", sender(type, path = null))
        }
    }

    @Test
    fun theProviderDecidesOnlyWhenTheSenderDidNot() {
        assertEquals(Route.OPML, IncomingRouting.byProvider("podcasts.opml", "application/octet-stream"))
        assertEquals(Route.OPML, IncomingRouting.byProvider("export", "text/x-opml"))
        assertEquals(Route.OPML, IncomingRouting.byProvider("EXPORT.OPML", null))
        assertEquals(Route.AUDIO, IncomingRouting.byProvider("song.mp3", "audio/mpeg"))
        assertEquals(Route.AUDIO, IncomingRouting.byProvider("song", null))
    }

    @Test
    fun videoNeverReachesTheAppButIsRefusedIfItDoes() {
        assertEquals(Route.REFUSE, sender("video/mp4"))
        assertEquals(Route.REFUSE, sender("video/webm"))
        assertEquals(Route.REFUSE, sender("VIDEO/MP4", path = "a.opml")) // a share, not a view
    }

    @Test
    fun aFileSchemeIsRefusedForAudioButStillOpensOpml() {
        assertEquals(Route.REFUSE, sender("audio/mpeg", scheme = "file"))
        assertEquals(Route.REFUSE, sender("application/ogg", scheme = "file"))
        assertEquals(Route.OPML, sender("text/x-opml", scheme = "file"))
        // After the provider decided audio, the scheme still refuses it.
        assertEquals(Route.REFUSE, IncomingRouting.guardScheme(Route.AUDIO, "file"))
        assertEquals(Route.AUDIO, IncomingRouting.guardScheme(Route.AUDIO, "content"))
        assertEquals(Route.OPML, IncomingRouting.guardScheme(Route.OPML, "file"))
    }

    @Test
    fun clipDataItemsAreDedupedWithExtraStreamKeepingOrder() {
        assertEquals(listOf("a", "b", "c"), IncomingRouting.collect(listOf("a", "b"), listOf("b", "c", "a")))
        assertEquals(listOf("x"), IncomingRouting.collect(emptyList(), listOf("x", "x")))
        assertEquals(emptyList<String>(), IncomingRouting.collect(emptyList<String>(), emptyList()))
    }
}
