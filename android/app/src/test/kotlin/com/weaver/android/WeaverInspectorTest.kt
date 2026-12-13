package com.weaver.android

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import com.weaver.data.record
import kotlinx.coroutines.runBlocking
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-rUS-w411dp-h891dp")
class WeaverInspectorTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private fun awaitText(text: String) {
        compose.waitUntil(5000) { compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
    }

    private fun seedHistory() {
        val app = compose.activity.application as WeaverApplication
        runBlocking {
            app.container.store.record(LIVE_SESSION) { writer -> sampleConnections.forEach { writer.offer(it) } }
        }
        awaitText("example.weather")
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
        compose.onNode(hasSetTextAction()).performTextInput("missing")
        compose.onNodeWithText("Clear history").performScrollTo().performClick()
        compose.onNodeWithText("Clear").performClick()
        awaitText("No saved connections")
        compose.onNodeWithText("No saved connections").assertIsDisplayed()
    }

    @Test fun setupKeepsSearchAndMakesCaptureStatusExplicit() {
        seedHistory()
        compose.onNode(hasSetTextAction()).performTextInput("reader")
        compose.onNodeWithText("Setup").performClick()
        compose.onNodeWithText("Review VPN settings").assertIsDisplayed()
        compose.onNodeWithText("Back to traffic").performClick()
        compose.onNodeWithText("reader").assertIsDisplayed()
        compose.onNodeWithText("example.reader").assertIsDisplayed()
    }

    @Test fun setupRechecksLocalCertificateWithoutCreatingOrReplacingIt() {
        val file = compose.activity.noBackupFilesDir.resolve("public.der")
        val missing = compose.activity.getString(R.string.cert_missing)
        compose.onNodeWithText("Setup").performClick()
        awaitText(missing)
        compose.onNodeWithText(missing).performScrollTo().assertIsDisplayed()
        org.junit.Assert.assertFalse(file.exists())
        compose.onNodeWithText("Back to traffic").performScrollTo().performClick()
        file.writeText("damaged")
        try {
            compose.onNodeWithText("Setup").performClick()
            val malformed = compose.activity.getString(R.string.cert_malformed)
            awaitText(malformed)
            compose.onNodeWithText(malformed).performScrollTo().assertIsDisplayed()
            org.junit.Assert.assertEquals("damaged", file.readText())
        } finally {
            file.delete()
        }
    }

    @Test fun failureExplanationIsScopedToTheSelectedConnection() {
        seedHistory()
        val explanation = compose.activity.getString(R.string.failure_no_transfer)
        compose.onNodeWithText("forecast.example").performClick()
        compose.onNodeWithText(explanation).assertIsDisplayed()
        compose.onNodeWithText("Possible certificate pinning").assertDoesNotExist()
        compose.onNodeWithText("Back to traffic").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("news")
        compose.onNodeWithText("news.example").performClick()
        compose.onNodeWithText(explanation).assertDoesNotExist()
        compose.onNodeWithText("198.51.100.10:443").assertIsDisplayed()
    }

    @Test fun inspectSampleAndReturnToSearch() {
        seedHistory()
        compose.onNodeWithText("By domain").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("forecast")
        compose.onNodeWithText("example.weather").performClick()
        compose.onNodeWithText("[2001:db8::10]:443").assertIsDisplayed()
        compose.onNodeWithText("Back to traffic").performClick()
        compose.onNodeWithText("forecast").assertIsDisplayed()
        compose.onNodeWithText("By domain").assertIsSelected()
        compose.onNode(hasSetTextAction()).performTextInput("missing")
        compose.onNodeWithText("Reset filters").performClick()
        compose.onNodeWithText("images.example").assertIsDisplayed()
    }
}
