package com.weaver.android

import com.weaver.data.CaKeyStore
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.spec.ECGenParameterSpec

/** Software keys stand in for AndroidKeyStore, which Robolectric does not provide. */
internal class MemoryCaKeys : CaKeyStore {
    var pair: KeyPair? = null
    var created = 0
    var failing = false

    override fun load(): KeyPair? = if (failing) error("Keystore offline") else pair
    override fun create(): KeyPair {
        if (failing) error("Keystore offline")
        created++
        return KeyPairGenerator.getInstance("EC")
            .apply { initialize(ECGenParameterSpec("secp256r1")) }
            .generateKeyPair().also { pair = it }
    }
    override fun delete() { pair = null }
}
