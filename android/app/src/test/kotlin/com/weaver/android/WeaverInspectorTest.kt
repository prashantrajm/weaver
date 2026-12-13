package com.weaver.android

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelectable
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextClearance
import com.weaver.data.record
import kotlinx.coroutines.runBlocking
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.onNodeWithContentDescription
import com.weaver.model.Exchange
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w411dp-h891dp")
class WeaverInspectorTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private val keys = MemoryCaKeys()
    private val container get() = (compose.activity.application as WeaverApplication).container

    private val saved = mutableListOf<ByteArray>()

    @Before fun useSoftwareKeys() {
        container.caKeys = keys
        container.downloads = DownloadsWriter { _, _, bytes -> saved += bytes; true }
    }

    private fun text(id: Int) = compose.activity.getString(id)

    /** Selects a bottom navigation tab by its label. */
    private fun tab(label: String) {
        compose.onNode(hasText(label) and isSelectable()).performClick()
        compose.waitForIdle()
    }

    private fun openSetupAndAwait(id: Int) {
        tab("HTTPS")
        awaitText(text(id))
        compose.onNodeWithText(text(id)).performScrollTo().assertIsDisplayed()
    }

    private fun back() = compose.onNodeWithContentDescription("Back").performClick()

    /** Opens the clickable row showing [text], skipping titles with the same text. */
    private fun openRow(text: String) = compose.onNode(hasText(text) and hasClickAction()).performClick()

    /** Opens a domain from the Traffic home. */
    private fun openDomain(host: String) {
        compose.onNodeWithText("Domains").performClick()
        awaitText(host)
        compose.onNodeWithText(host).performClick()
        awaitText("All")
    }

    private fun awaitText(text: String, substring: Boolean = false) {
        compose.waitUntil(5000) { compose.onAllNodesWithText(text, substring).fetchSemanticsNodes().isNotEmpty() }
    }

    private fun seedHistory() {
        val app = compose.activity.application as WeaverApplication
        runBlocking {
            app.container.store.record(LIVE_SESSION) { writer -> sampleConnections.forEach { writer.offer(it) } }
        }
        awaitText("example.weather")
    }

    @Test fun firstRunRequiresVerificationAndConsentBeforeReview() {
        container.prepareVpn = { null }
        container.pipeline = PipelineRunner { ca, _, _, _, _ -> pem(ca) }
        container.serverRoots = { ByteArray(0) }
        container.resolveHost = { java.net.InetAddress.getByAddress(byteArrayOf(192.toByte(), 0, 2, 1)) }
        container.chainTrust = ChainTrust { chain, _ -> chain }
        awaitText("Set up your first capture")
        compose.onNodeWithText("Set up your first capture").performClick()
        compose.onNodeWithText("Review VPN permission").performScrollTo().performClick()
        compose.onNodeWithText("Set up HTTPS").performScrollTo().performClick()
        awaitText(text(R.string.cert_create))
        compose.onNodeWithText(text(R.string.cert_create)).performScrollTo().performClick()
        awaitText(text(R.string.trust_run))
        compose.onNodeWithText("Continue with HTTPS").assertIsNotEnabled()
        compose.onNodeWithText(text(R.string.trust_run)).performScrollTo().performClick()
        awaitText(text(R.string.trust_verified))
        compose.onNodeWithText("Continue with HTTPS").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Decrypt HTTPS").performScrollTo().performClick()
        compose.onNodeWithText(text(R.string.agree)).performClick()
        compose.onNodeWithText("Continue with HTTPS").performScrollTo().performClick()
        compose.onNodeWithText("Continue").performScrollTo().performClick()
        compose.onNodeWithText("Continue").performScrollTo().performClick()
        compose.onNodeWithText("Review and start capture").performScrollTo().performClick()
        compose.onNodeWithText(text(R.string.consent_body_decrypt)).assertIsDisplayed()
        compose.onNodeWithText("Cancel").performClick()
        compose.onNodeWithText("Capture off").assertIsDisplayed()
    }

    @Test fun guideIsOptionalAndCanBeReopenedFromHttps() {
        awaitText("Set up your first capture")
        compose.onNodeWithText("Set up your first capture").performClick()
        compose.onNodeWithText("Allow a local VPN").assertIsDisplayed()
        compose.onNodeWithText("Close guide").performClick()
        tab("HTTPS")
        compose.onNodeWithText("Run setup guide").performScrollTo().performClick()
        compose.onNodeWithText("Review VPN permission").performScrollTo().assertIsDisplayed()
        org.junit.Assert.assertFalse(container.decryption.enabled.value)
        org.junit.Assert.assertFalse(container.certificateFile.exists())
    }

    @Test fun settingsApplyRetentionOnlyAfterConfirmationAndPersistTheme() {
        tab("Settings")
        compose.onNodeWithText("Dark").performClick()
        org.junit.Assert.assertEquals(Appearance.Dark, InspectorSettings(compose.activity).state.value.appearance)
        compose.onNodeWithText("1 day").performScrollTo().performClick()
        compose.onNodeWithText("Cancel").performClick()
        org.junit.Assert.assertEquals(7, container.settings.state.value.days)
        compose.onNodeWithText("1 day").performScrollTo().performClick()
        compose.onNodeWithText("Apply").performClick()
        compose.waitUntil(5000) { container.settings.state.value.days == 1 }
        org.junit.Assert.assertEquals(1, InspectorSettings(compose.activity).state.value.days)
    }

    @Test fun appScopeAffectsOnlySelectedPackageAndResetsOnlyItsRules() {
        seedHistory()
        val policy = container.passthrough
        policy.learn(10101, "api.example")
        policy.learn(10102, "unrelated.example")
        tab("Rules")
        awaitText("example.reader")
        compose.onNodeWithContentDescription("Include example.reader").assertIsOn().performClick()
        compose.onNodeWithContentDescription("Include example.reader").assertIsOff()
        compose.onNodeWithContentDescription("Include example.weather").assertIsOn()
        compose.onAllNodesWithText("Reset learned passthrough")[0].performClick()
        compose.waitUntil(5000) { policy.learned.value.size == 1 }
        org.junit.Assert.assertEquals(10102, policy.learned.value.single().uid)
        tab("Traffic")
        compose.onNodeWithText("Start").assertIsDisplayed()
    }

    @Test fun idleStartsEmptyAndRefusalLeavesCaptureOff() {
        awaitText("No saved connections")
        compose.onNodeWithText("Start").performClick()
        compose.onNodeWithText("Start a local VPN?").assertIsDisplayed()
        compose.onNodeWithText("Cancel").performClick()
        compose.onNodeWithText("Capture off").assertIsDisplayed()
        compose.onNodeWithText("Start").performClick()
        compose.onNodeWithText("Agree and continue").assertIsDisplayed()
    }

    @Test fun tileReviewIntentDoesNotStartCaptureWithoutConsent() {
        compose.activityRule.scenario.onActivity {
            androidx.test.platform.app.InstrumentationRegistry.getInstrumentation()
                .callActivityOnNewIntent(it, android.content.Intent(REVIEW_CAPTURE))
        }
        compose.onNodeWithText("Agree and continue").assertIsDisplayed()
        compose.activityRule.scenario.onActivity {
            org.junit.Assert.assertEquals(Phase.IDLE, (it.application as WeaverApplication).container.capture.phase.value)
        }
    }

    @Test fun clearHistoryRequiresConfirmation() {
        seedHistory()
        compose.onNodeWithContentDescription("More options").performClick()
        compose.onNodeWithText("Clear history").performClick()
        compose.onNodeWithText(text(R.string.clear_title)).assertIsDisplayed()
        compose.onNodeWithText("Clear").performClick()
        awaitText("No saved connections")
        compose.onNodeWithText("No saved connections").assertIsDisplayed()
    }

    @Test fun setupKeepsSearchAndMakesCaptureStatusExplicit() {
        seedHistory()
        compose.onNode(hasSetTextAction()).performTextInput("reader")
        tab("HTTPS")
        compose.onNodeWithText("Review VPN settings").performScrollTo().assertIsDisplayed()
        tab("Traffic")
        compose.onNodeWithText("reader").assertIsDisplayed()
        compose.onNodeWithText("example.reader").assertIsDisplayed()
        compose.onNodeWithText("example.weather").assertDoesNotExist()
    }

    @Test fun setupRechecksLocalCertificateWithoutCreatingOrReplacingIt() {
        val file = compose.activity.noBackupFilesDir.resolve("public.der")
        val missing = compose.activity.getString(R.string.cert_missing)
        tab("HTTPS")
        awaitText(missing)
        compose.onNodeWithText(missing).performScrollTo().assertIsDisplayed()
        org.junit.Assert.assertFalse(file.exists())
        tab("Traffic")
        file.writeText("damaged")
        try {
            tab("HTTPS")
            val malformed = compose.activity.getString(R.string.cert_malformed)
            awaitText(malformed)
            compose.onNodeWithText(malformed).performScrollTo().assertIsDisplayed()
            org.junit.Assert.assertEquals("damaged", file.readText())
        } finally {
            file.delete()
        }
    }

    @Test fun setupCreatesTheCaOnlyWhenAsked() {
        val file = container.certificateFile
        openSetupAndAwait(R.string.cert_create_hint)
        org.junit.Assert.assertFalse(file.exists())
        org.junit.Assert.assertEquals(0, keys.created)
        compose.onNodeWithText(text(R.string.cert_replace_note)).assertDoesNotExist()
        compose.onNodeWithText(text(R.string.cert_create)).performScrollTo().performClick()
        awaitText(text(R.string.cert_current))
        compose.onNodeWithText(text(R.string.cert_current)).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText(text(R.string.cert_create)).assertDoesNotExist()
        compose.onNodeWithText(text(R.string.cert_replace)).assertDoesNotExist()
        org.junit.Assert.assertEquals(1, keys.created)
        org.junit.Assert.assertTrue(file.isFile)

        // Revisiting Setup reuses the pair.
        val bytes = file.readBytes()
        tab("Traffic")
        openSetupAndAwait(R.string.cert_current)
        compose.onNodeWithText(text(R.string.cert_create)).assertDoesNotExist()
        org.junit.Assert.assertArrayEquals(bytes, file.readBytes())
        org.junit.Assert.assertEquals(1, keys.created)
    }

    @Test fun installGuideAppearsOnlyForACurrentCaAndSavesOnRequest() {
        openSetupAndAwait(R.string.cert_create_hint)
        compose.onNodeWithText(text(R.string.export_action)).assertDoesNotExist()
        compose.onNodeWithText(text(R.string.cert_create)).performScrollTo().performClick()
        awaitText(text(R.string.export_action))
        org.junit.Assert.assertTrue(saved.isEmpty())
        compose.onNodeWithText(text(R.string.install_steps_generic)).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText(text(R.string.export_action)).performScrollTo().performClick()
        val done = compose.activity.getString(R.string.export_done, EXPORT_NAME)
        awaitText(done)
        compose.onNodeWithText(done).performScrollTo().assertIsDisplayed()
        org.junit.Assert.assertArrayEquals(pem(container.certificateFile.readBytes()), saved.single())
    }

    @Test fun setupExplainsALostKeyAndReplacesOnRequest() {
        container.authority.ensure()
        val old = container.certificateFile.readBytes()
        keys.pair = null
        openSetupAndAwait(R.string.cert_key_missing)
        compose.onNodeWithText(text(R.string.cert_replace_note)).performScrollTo().assertIsDisplayed()
        org.junit.Assert.assertArrayEquals(old, container.certificateFile.readBytes())
        compose.onNodeWithText(text(R.string.cert_replace)).performScrollTo().performClick()
        compose.waitUntil(5000) { compose.onAllNodesWithText(text(R.string.cert_key_missing)).fetchSemanticsNodes().isEmpty() }
        awaitText(text(R.string.cert_current))
        compose.onNodeWithText(text(R.string.cert_replace)).assertDoesNotExist()
        org.junit.Assert.assertEquals(2, keys.created)
        org.junit.Assert.assertFalse(old.contentEquals(container.certificateFile.readBytes()))
    }

    @Test fun setupOffersNoActionWhenTheKeystoreFails() {
        keys.failing = true
        openSetupAndAwait(R.string.cert_keystore_unavailable)
        compose.onNodeWithText(text(R.string.cert_create)).assertDoesNotExist()
        compose.onNodeWithText(text(R.string.cert_replace)).assertDoesNotExist()
        org.junit.Assert.assertFalse(container.certificateFile.exists())
    }

    @Test fun decryptionNeedsACertificateAndItsOwnConsent() {
        val toggle = { compose.onNodeWithContentDescription("Decrypt HTTPS") }
        openSetupAndAwait(R.string.decrypt_needs_cert)
        toggle().performScrollTo().assertIsNotEnabled().assertIsOff()
        compose.onNodeWithText(text(R.string.cert_create)).performScrollTo().performClick()
        awaitText(text(R.string.export_action))
        compose.waitUntil(5000) { compose.onAllNodesWithText(text(R.string.decrypt_needs_cert)).fetchSemanticsNodes().isEmpty() }
        toggle().performScrollTo().assertIsEnabled().performClick()
        compose.onNodeWithText(text(R.string.decrypt_consent_title)).assertIsDisplayed()
        compose.onNodeWithText(compose.activity.getString(android.R.string.cancel)).performClick()
        toggle().assertIsOff()
        org.junit.Assert.assertFalse(container.decryption.enabled.value)
        toggle().performClick()
        compose.onNodeWithText(text(R.string.agree)).performClick()
        toggle().assertIsOn()
        org.junit.Assert.assertTrue(container.decryption.enabled.value)
        compose.onNodeWithText(text(R.string.decrypt_next_start)).performScrollTo().assertIsDisplayed()

        // The capture disclosure now describes content inspection.
        tab("Traffic")
        compose.onNodeWithText("Start").performClick()
        compose.onNodeWithText(text(R.string.consent_body_decrypt)).assertIsDisplayed()
        compose.onNodeWithText("Cancel").performClick()

        openSetupAndAwait(R.string.export_action)
        toggle().performScrollTo().assertIsOn().performClick()
        compose.waitForIdle()
        toggle().assertIsOff()
        org.junit.Assert.assertFalse(container.decryption.enabled.value)
    }

    @Test fun detailShowsDecryptedRequestsWithHeadersAndBodies() {
        seedHistory()
        val exchange = Exchange(
            1, 77, 1000, "POST", "https://news.example/v1/items?page=2", "HTTP/2.0", "Content-Type: application/json\n",
            status = 201, responseHeaders = "Server: test\n", requestBytes = 11, responseBytes = 9,
            requestComplete = true, responseComplete = true,
        )
        runBlocking {
            container.store.record(LIVE_SESSION) { it.offer(exchange) }
            container.store.bodies.append(LIVE_SESSION, 77, false, "{\"q\":\"one\"}".toByteArray())
            container.store.bodies.append(LIVE_SESSION, 77, true, "{\"ok\":1}".toByteArray())
        }
        openDomain("news.example")
        awaitText("/v1/items?page=2")
        compose.onNodeWithText("201").assertIsDisplayed()
        compose.onNodeWithText("/v1/items?page=2").performClick()
        awaitText("Overview")
        compose.onNodeWithText("https://news.example/v1/items?page=2").assertIsDisplayed()
        compose.onNodeWithText("Request").performClick()
        awaitText("{\"q\":\"one\"}")
        compose.onNodeWithText("Content-Type").assertIsDisplayed()
        compose.onNodeWithText("Response").performClick()
        awaitText("{\"ok\":1}")
        compose.onNodeWithText("Server").assertIsDisplayed()
        compose.onNodeWithText("test").assertIsDisplayed()

        // Back returns to the domain, then to the list; another domain shows only its own rows.
        back()
        awaitText("All")
        back()
        compose.onNodeWithText("forecast.example").performClick()
        awaitText("All")
        compose.onNodeWithText("/v1/items?page=2").assertDoesNotExist()
    }

    @Test fun passthroughRulesCanBeAddedRemovedAndLearnedPairsForgotten() {
        container.passthrough.learn(10123, "pinned.example")
        tab("Rules")
        awaitText(text(R.string.passthrough_title))
        compose.onNodeWithText(compose.activity.getString(R.string.rule_app, "com.android.vending")).performScrollTo().assertIsDisplayed()
        val input = compose.onNode(hasSetTextAction() and androidx.compose.ui.test.hasText(text(R.string.passthrough_input)))
        input.performScrollTo().performTextInput("not a host")
        compose.onNodeWithText(text(R.string.add_host)).performScrollTo().performClick()
        compose.onNodeWithText(text(R.string.invalid_host)).performScrollTo().assertIsDisplayed()
        input.performTextClearance()
        input.performTextInput("*.Bank.Example")
        compose.onNodeWithText(text(R.string.add_host)).performClick()
        val rule = compose.activity.getString(R.string.rule_host, "*.bank.example")
        compose.onNodeWithText(rule).performScrollTo().assertIsDisplayed()
        org.junit.Assert.assertEquals(
            com.weaver.data.PassthroughPolicy.Reason.BYPASS,
            container.passthrough.reason(1, emptyList(), "api.bank.example"),
        )
        compose.onAllNodesWithText(text(R.string.remove))[0].performScrollTo().performClick()
        compose.onNodeWithText(compose.activity.getString(R.string.rule_app, "com.android.vending")).assertDoesNotExist()

        compose.onNodeWithText(compose.activity.getString(R.string.learned_entry, "UID 10123", "pinned.example")).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText(compose.activity.getString(R.string.forget_learned, 1)).performScrollTo().performClick()
        compose.onNodeWithText(text(R.string.learned_none)).performScrollTo().assertIsDisplayed()
        org.junit.Assert.assertTrue(container.passthrough.learned.value.isEmpty())
    }

    @Test fun trustCheckRunsOnRequestAndReportsAndroidsVerdict() {
        container.pipeline = PipelineRunner { ca, _, _, _, _ -> pem(ca) }
        container.serverRoots = { ByteArray(0) }
        container.resolveHost = { java.net.InetAddress.getByAddress(byteArrayOf(192.toByte(), 0, 2, 1)) }
        var trusted = false
        container.chainTrust = ChainTrust { chain, _ ->
            if (!trusted) throw java.security.cert.CertificateException("not installed")
            chain
        }
        container.authority.ensure()
        openSetupAndAwait(R.string.trust_run)
        compose.onNodeWithText(text(R.string.trust_run)).performScrollTo().performClick()
        awaitText(text(R.string.trust_not_trusted))
        compose.onNodeWithText(text(R.string.trust_not_trusted)).performScrollTo().assertIsDisplayed()
        trusted = true
        compose.onNodeWithText(text(R.string.trust_run)).performScrollTo().performClick()
        awaitText(text(R.string.trust_verified))
        compose.onNodeWithText(text(R.string.trust_verified)).performScrollTo().assertIsDisplayed()
        compose.activityRule.scenario.moveToState(androidx.lifecycle.Lifecycle.State.STARTED)
        compose.activityRule.scenario.moveToState(androidx.lifecycle.Lifecycle.State.RESUMED)
        compose.onNodeWithText(text(R.string.trust_verified)).assertDoesNotExist()
    }

    @Test fun upgradedRequestsListWebSocketMessages() {
        seedHistory()
        val socket = Exchange(
            1, 88, 1000, "GET", "https://news.example/live", "HTTP/1.1", "Upgrade: websocket\n",
            status = 101, responseHeaders = "Upgrade: websocket\n", responseComplete = true,
        )
        runBlocking {
            container.store.record(LIVE_SESSION) { it.offer(socket) }
            container.store.bodies.appendMessage(LIVE_SESSION, 88, com.weaver.data.SocketMessage(true, 1, "subscribe".toByteArray(), 9))
            container.store.bodies.appendMessage(LIVE_SESSION, 88, com.weaver.data.SocketMessage(false, 2, byteArrayOf(1), 4096))
        }
        openDomain("news.example")
        awaitText("/live")
        compose.onNodeWithText("/live").performClick()
        awaitText("Messages")
        compose.onNodeWithText("Messages").performClick()
        awaitText("→ subscribe")
        compose.onNodeWithText(compose.activity.getString(R.string.messages, 2)).performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("← " + compose.activity.getString(R.string.binary_body, 4096)).performScrollTo().assertIsDisplayed()
    }

    @Test fun failureExplanationIsScopedToTheSelectedConnection() {
        seedHistory()
        val explanation = compose.activity.getString(R.string.failure_no_transfer)
        openDomain("forecast.example")
        openRow("forecast.example")
        awaitText(explanation)
        compose.onNodeWithText(explanation).assertIsDisplayed()
        compose.onNodeWithText("Possible certificate pinning").assertDoesNotExist()
        back()
        back()
        compose.onNode(hasSetTextAction()).performTextInput("news")
        compose.onNodeWithText("news.example").performClick()
        awaitText("All")
        openRow("news.example")
        awaitText("198.51.100.10:443")
        compose.onNodeWithText(explanation).assertDoesNotExist()
    }

    @Config(sdk = [35], qualifiers = "en-rUS-w1250dp-h900dp")
    @Test fun expandedLayoutKeepsListBesideDetails() {
        seedHistory()
        compose.onNodeWithText("Domains").performClick()
        compose.onNodeWithText("forecast.example").performClick()
        awaitText("All")
        compose.onNodeWithText("news.example").assertIsDisplayed().performClick()
        awaitText("↑824 B", substring = true)
        compose.onNodeWithText("images.example").assertIsDisplayed()
    }

    @Test fun inspectSampleAndReturnToSearch() {
        seedHistory()
        compose.onNodeWithText("Domains").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("forecast")
        compose.onNodeWithText("forecast.example").performClick()
        awaitText("All")
        openRow("forecast.example")
        awaitText("[2001:db8::10]:443")
        back()
        back()
        compose.onNodeWithText("forecast").assertIsDisplayed()
        compose.onNodeWithText("Domains").assertIsSelected()
        compose.onNode(hasSetTextAction()).performTextInput("missing")
        compose.onNodeWithText("Reset filters").performClick()
        compose.onNodeWithText("images.example").assertIsDisplayed()
    }

    @Test fun pinnedAppsStayOnTop() {
        seedHistory()
        compose.onNodeWithText("Unknown app").assertIsDisplayed()
        compose.onNodeWithText("example.reader").performClick()
        compose.onNodeWithContentDescription("Pin to top").performClick()
        compose.waitUntil(5000) { container.settings.pins.value.isNotEmpty() }
        back()
        compose.onNodeWithContentDescription("Pinned").assertIsDisplayed()
        org.junit.Assert.assertEquals(setOf(com.weaver.traffic.SourceKey.app(10101)), container.settings.pins.value)
        container.settings.pin(com.weaver.traffic.SourceKey.app(10101), false)
    }
}
