package com.blackholecast.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ShareLinkRoutingTest {
    @Test
    fun theShareHostOverHttpsIsForwarded() {
        val url = "https://share.blackholecast.com/k3m9x2abq?t=90"
        assertEquals(url, ShareLinkRouting.accept("android.intent.action.VIEW", url))
    }

    @Test
    fun theCustomSchemeIsForwarded() {
        val url = "blackholecast://share/k3m9x2abq"
        assertEquals(url, ShareLinkRouting.accept("android.intent.action.VIEW", url))
    }

    @Test
    fun hostCaseIsIgnored() {
        val url = "https://SHARE.blackholecast.com/k3m9x2abq"
        assertEquals(url, ShareLinkRouting.accept("android.intent.action.VIEW", url))
    }

    @Test
    fun everythingElseIsRefused() {
        for (url in listOf(
            "http://share.blackholecast.com/k3m9x2abq",
            "https://blackholecast.com/k3m9x2abq",
            "https://share.blackholecast.com.evil.example/k3m9x2abq",
            "https://user@share.blackholecast.com/k3m9x2abq",
            "blackholecast://player",
            "content://media/external/audio/1",
            "file:///sdcard/a.opml",
            "not a url",
            "",
        )) {
            assertNull(url, ShareLinkRouting.accept("android.intent.action.VIEW", url))
        }
        assertNull(ShareLinkRouting.accept("android.intent.action.SEND", "https://share.blackholecast.com/k3m9x2abq"))
        assertNull(ShareLinkRouting.accept("android.intent.action.VIEW", null))
        assertNull(ShareLinkRouting.accept(null, "https://share.blackholecast.com/k3m9x2abq"))
    }
}
