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

    private fun awaitText(text: String) {
        compose.waitUntil(5000) { compose.onAllNodesWithText(text).fetchSemanticsNodes().isNotEmpty() }
    }

    @Before fun loadSession() {
        awaitText("Load samples")
        compose.onNodeWithText("Load samples").performClick()
        awaitText("Sample data · Capture off")
    }

    @Test fun clearAndRestoreSamples() {
        compose.onNode(hasSetTextAction()).performTextInput("missing")
        compose.onNodeWithText("Clear samples").performScrollTo().performClick()
        awaitText("Load samples")
        compose.onNodeWithText("No saved connections").assertIsDisplayed()
        compose.onNodeWithText("Load samples").performClick()
        awaitText("example.weather")
        compose.onNodeWithText("example.weather").assertIsDisplayed()
    }

    @Test fun setupKeepsSearchAndMakesCaptureStatusExplicit() {
        compose.onNode(hasSetTextAction()).performTextInput("reader")
        compose.onNodeWithText("Setup").performClick()
        compose.onNodeWithText("Capture unavailable").assertIsDisplayed()
        compose.onNodeWithText("Back to traffic").performClick()
        compose.onNodeWithText("reader").assertIsDisplayed()
        compose.onNodeWithText("example.reader").assertIsDisplayed()
    }

    @Test fun inspectSampleAndReturnToSearch() {
        compose.onNodeWithText("Sample data · Capture off").assertIsDisplayed()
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
