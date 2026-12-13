package com.weaver.android

import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class DetailPresentationTest {
    private fun preview(text: String, type: String) = describeBody(text.toByteArray(), "Content-Type: application/$type", 0)

    @Test fun formatsStructuredBodiesAndKeepsRawFallback() {
        assertTrue(preview("""{"a":1}""", "json").formatted!!.contains('\n'))
        assertTrue(preview("<a><b/></a>", "xml").formatted!!.contains("  <b>"))
        assertEquals("q = one two", preview("q=one+two", "x-www-form-urlencoded").formatted)
        assertNull(preview("{", "json").formatted)
        assertNull(preview("<!DOCTYPE a><a/>", "xml").formatted)
        assertEquals("00 ff", describeBody(byteArrayOf(0, -1), null, 2).hex)
    }
}
