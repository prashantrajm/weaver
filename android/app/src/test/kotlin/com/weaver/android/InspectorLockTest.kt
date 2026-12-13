package com.weaver.android

import org.junit.Assert.*
import org.junit.Test

class InspectorLockTest {
    private var persisted = false
    private var reply: (Boolean) -> Unit = {}
    private fun lock() = InspectorLock(persisted, { persisted = it }, { reply = it })

    @Test fun enablingRequiresAuthenticationAndGrantDoesNotSurviveBackground() {
        val gate = lock()
        gate.authenticate(true)
        reply(false)
        assertFalse(persisted)
        gate.authenticate(true)
        reply(true)
        assertTrue(persisted)
        assertFalse(gate.locked)
        gate.background()
        assertTrue(gate.locked)
        gate.authenticate()
        reply(false)
        assertTrue(gate.locked)
        gate.authenticate()
        reply(true)
        assertFalse(gate.locked)
        assertTrue(lock().locked)
    }

    @Test fun disposedCallbackCannotGrantOrDisable() {
        persisted = true
        val gate = lock()
        gate.authenticate(false)
        reply(true)
        assertTrue(gate.locked)
        gate.authenticate()
        gate.dispose()
        reply(true)
        assertTrue(gate.locked)
        assertTrue(persisted)
    }
}
