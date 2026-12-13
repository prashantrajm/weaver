package com.weaver.android.ui

import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.adaptive.ExperimentalMaterial3AdaptiveApi
import androidx.compose.material3.adaptive.navigation3.ListDetailSceneStrategy
import androidx.compose.material3.adaptive.navigation3.rememberListDetailSceneStrategy
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteItem
import androidx.compose.material3.adaptive.navigationsuite.NavigationSuiteScaffold
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.navigation3.rememberViewModelStoreNavEntryDecorator
import androidx.navigation3.runtime.NavBackStack
import androidx.navigation3.runtime.NavEntry
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.runtime.entryProvider
import androidx.navigation3.runtime.rememberDecoratedNavEntries
import androidx.navigation3.runtime.rememberNavBackStack
import androidx.navigation3.runtime.rememberSaveableStateHolderNavEntryDecorator
import androidx.navigation3.scene.Scene
import androidx.navigation3.ui.NavDisplay
import com.weaver.android.AppContainer
import com.weaver.android.InspectorLock
import com.weaver.android.R
import com.weaver.android.busy
import com.weaver.android.https.DeveloperHelper
import com.weaver.android.https.HttpsScreen
import com.weaver.android.onboarding.SetupWizard
import com.weaver.android.rules.RulesScreen
import com.weaver.android.rules.RulesViewModel
import com.weaver.android.settings.SettingsScreen
import com.weaver.android.traffic.CaptureUi
import com.weaver.android.traffic.ConnectionScreen
import com.weaver.android.traffic.ConnectionViewModel
import com.weaver.android.traffic.RequestScreen
import com.weaver.android.traffic.RequestViewModel
import com.weaver.android.traffic.SourceScreen
import com.weaver.android.traffic.SourceViewModel
import com.weaver.android.traffic.SourcesScreen
import com.weaver.android.traffic.SourcesViewModel
import com.weaver.android.ui.components.EmptyState
import com.weaver.android.ui.components.LocalAppIdentities
import com.weaver.android.ui.navigation.AppSettings
import com.weaver.android.ui.navigation.ConnectionInfo
import com.weaver.android.ui.navigation.DeveloperGuide
import com.weaver.android.ui.navigation.Https
import com.weaver.android.ui.navigation.Request
import com.weaver.android.ui.navigation.Route
import com.weaver.android.ui.navigation.Rules
import com.weaver.android.ui.navigation.Source
import com.weaver.android.ui.navigation.Sources
import com.weaver.android.ui.navigation.Tab
import com.weaver.android.ui.navigation.TabIcon

/** Platform actions that need the activity: VPN consent, system settings and the tile prompt. */
internal interface SystemActions {
    /** Asks Android for VPN consent if needed, then starts capture. Call only after the disclosure. */
    fun startCapture()
    fun stopCapture()
    fun openVpnSettings()
    fun openSecuritySettings()
    fun addTile()
}

private const val TAB_KEY = "weaver.tab"

/**
 * The tab shell. Each tab keeps its own back stack, so switching tabs never loses
 * a half-explored request. Back from another tab's root returns to Traffic.
 * On wide windows Traffic shows its list, source and request as adaptive panes.
 */
@OptIn(ExperimentalMaterial3AdaptiveApi::class)
@Composable
internal fun WeaverApp(
    container: AppContainer,
    lock: InspectorLock,
    actions: SystemActions,
    device: String,
    review: Boolean,
    onReviewed: () -> Unit,
) {
    val capture = rememberCaptureUi(container)
    var current by rememberSaveable { mutableStateOf(Tab.TRAFFIC) }
    var wizard by rememberSaveable { mutableStateOf(false) }
    var disclosure by rememberSaveable { mutableStateOf(false) }

    // The tile opens Weaver to review before capture. Consent stays with the user.
    LaunchedEffect(review) {
        if (review) {
            wizard = false
            current = Tab.TRAFFIC
            if (!capture.active) disclosure = true
            onReviewed()
        }
    }

    val stacks: Map<Tab, NavBackStack<NavKey>> = Tab.entries.associateWith { rememberNavBackStack(it.root) }
    val traffic = stacks.getValue(Tab.TRAFFIC)
    val https = stacks.getValue(Tab.HTTPS)

    val provider = entryProvider<NavKey> {
        entry<Sources>(
            metadata = tab(Tab.TRAFFIC) + ListDetailSceneStrategy.listPane(detailPlaceholder = {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    EmptyState("Select an app or domain", "Its requests appear here.")
                }
            }),
        ) {
            val model = viewModel { SourcesViewModel(container.live, container.settings) }
            val state by model.state.collectAsStateWithLifecycle()
            val kind by model.kind.collectAsStateWithLifecycle()
            val search by model.search.collectAsStateWithLifecycle()
            val ui = rememberCaptureUi(container)
            SourcesScreen(
                state, kind, search, ui,
                onKind = model::show,
                onSearch = model::search,
                // One source at a time: on wide windows a new choice replaces the detail pane.
                onOpen = { traffic.retainAll(listOf(Sources)); traffic.add(Source(it)) },
                onPin = model::pin,
                onStart = { disclosure = true },
                onStop = { if (ui.managed) actions.openVpnSettings() else actions.stopCapture() },
                onGuide = { wizard = true },
                onClearAll = {
                    traffic.retainAll(listOf(Sources))
                    model.clearAll()
                },
                onRetry = model::retry,
            )
        }
        entry<Source>(metadata = tab(Tab.TRAFFIC) + ListDetailSceneStrategy.detailPane()) { route ->
            val key = route.key
            val model = viewModel(key = route.source) { SourceViewModel(container.live, key, container.settings) }
            val state by model.state.collectAsStateWithLifecycle()
            val filter by model.filter.collectAsStateWithLifecycle()
            val search by model.search.collectAsStateWithLifecycle()
            val ui = rememberCaptureUi(container)
            SourceScreen(
                state, key.kind, key.value, filter, search, model.clearScope, ui.active,
                onFilter = model::filter,
                onSearch = model::search,
                onPin = model::togglePin,
                onClear = { model.clear { traffic.pop(route) } },
                onRequest = { traffic.replaceAbove(route, Request(it)) },
                onConnection = { traffic.replaceAbove(route, ConnectionInfo(it)) },
                onBack = { traffic.pop(route) },
            )
        }
        entry<Request>(metadata = tab(Tab.TRAFFIC) + ListDetailSceneStrategy.extraPane()) { route ->
            val model = viewModel(key = "request-${route.exchangeId}") { RequestViewModel(container.live, route.exchangeId) }
            val state by model.state.collectAsStateWithLifecycle()
            RequestScreen(
                state, model::body, model::messages,
                onConnection = { traffic.open(ConnectionInfo(it)) },
                onBack = { traffic.pop(route) },
            )
        }
        entry<ConnectionInfo>(metadata = tab(Tab.TRAFFIC) + ListDetailSceneStrategy.extraPane()) { route ->
            val model = viewModel(key = "connection-${route.connectionId}") { ConnectionViewModel(container.live, route.connectionId) }
            val state by model.state.collectAsStateWithLifecycle()
            ConnectionScreen(state, onRequest = { traffic.open(Request(it)) }, onBack = { traffic.pop(route) })
        }
        entry<Rules>(metadata = tab(Tab.RULES)) {
            val model = viewModel { RulesViewModel(container) }
            val rows by model.state.collectAsStateWithLifecycle()
            RulesScreen(rows, container.passthrough, model::scope, model::forget)
        }
        entry<Https>(metadata = tab(Tab.HTTPS)) {
            val preferences by container.settings.state.collectAsStateWithLifecycle()
            val ui = rememberCaptureUi(container)
            HttpsScreen(
                container, preferences, ui.phase.busy, device,
                onGuide = { wizard = true },
                onDeveloperGuide = { https.open(DeveloperGuide) },
                onOpenSecurity = actions::openSecuritySettings,
                onReviewVpn = actions::openVpnSettings,
                onAddTile = actions::addTile,
            )
        }
        entry<DeveloperGuide>(metadata = tab(Tab.HTTPS)) { route -> DeveloperHelper { https.pop(route) } }
        entry<AppSettings>(metadata = tab(Tab.SETTINGS)) {
            val preferences by container.settings.state.collectAsStateWithLifecycle()
            val ui = rememberCaptureUi(container)
            SettingsScreen(container, lock, preferences, ui.phase, actions::openVpnSettings, actions::openSecuritySettings)
        }
    }

    val decorators = listOf(
        rememberSaveableStateHolderNavEntryDecorator<NavKey>(),
        rememberViewModelStoreNavEntryDecorator<NavKey>(),
    )
    // Every tab's entries stay decorated, so switching tabs keeps their state and view models.
    val entries: Map<Tab, List<NavEntry<NavKey>>> = Tab.entries.associateWith { tab ->
        rememberDecoratedNavEntries(stacks.getValue(tab), decorators, provider)
    }
    val home = entries.getValue(Tab.TRAFFIC)
    val shown = if (current == Tab.TRAFFIC) home else home + entries.getValue(current)

    if (wizard && !capture.phase.busy) {
        SetupWizard(container, actions::openSecuritySettings, actions::openVpnSettings, { wizard = false }) {
            wizard = false
            current = Tab.TRAFFIC
            disclosure = true
        }
    } else {
        NavigationSuiteScaffold(
            navigationItems = {
                Tab.entries.forEach { tab ->
                    val selected = tab == current
                    NavigationSuiteItem(
                        selected = selected,
                        onClick = {
                            // Reselecting a tab returns it to its root.
                            if (selected) stacks.getValue(tab).retainAll(listOf(tab.root)) else current = tab
                        },
                        icon = { TabIcon(if (selected) tab.selectedIcon else tab.icon) },
                        label = { Text(tab.label) },
                    )
                }
            },
        ) {
            NavDisplay(
                entries = shown,
                sceneStrategies = listOf(rememberListDetailSceneStrategy()),
                transitionSpec = { transition(forward = true) },
                popTransitionSpec = { transition(forward = false) },
                predictivePopTransitionSpec = { transition(forward = false) },
                onBack = {
                    val stack = stacks.getValue(current)
                    if (stack.size > 1) stack.removeAt(stack.lastIndex) else current = Tab.TRAFFIC
                },
            )
        }
    }

    if (disclosure) {
        AlertDialog(
            onDismissRequest = { disclosure = false },
            title = { Text(stringResource(R.string.consent_title)) },
            text = {
                Text(
                    stringResource(if (capture.decrypt) R.string.consent_body_decrypt else R.string.consent_body),
                    Modifier.verticalScroll(rememberScrollState()),
                )
            },
            confirmButton = {
                TextButton({
                    disclosure = false
                    actions.startCapture()
                }) { Text(stringResource(R.string.agree)) }
            },
            dismissButton = { TextButton({ disclosure = false }) { Text(stringResource(android.R.string.cancel)) } },
        )
    }
}

@Composable
private fun rememberCaptureUi(container: AppContainer): CaptureUi {
    val phase by container.capture.phase.collectAsStateWithLifecycle()
    val inspecting by container.capture.decrypting.collectAsStateWithLifecycle()
    val managed by container.capture.alwaysOn.collectAsStateWithLifecycle()
    val dropped by container.capture.dropped.collectAsStateWithLifecycle()
    val decrypt by container.decryption.enabled.collectAsStateWithLifecycle()
    return CaptureUi(phase, decrypt, inspecting, managed, dropped)
}

@Composable
private fun TabIcon(icon: TabIcon) = when (icon) {
    is TabIcon.Vector -> Icon(icon.image, contentDescription = null)
    is TabIcon.Drawable -> Icon(painterResource(icon.id), contentDescription = null)
}

private fun tab(tab: Tab): Map<String, Any> = mapOf(TAB_KEY to tab)

private fun Scene<NavKey>.tab() = entries.lastOrNull()?.metadata?.get(TAB_KEY)

/** Pushes within a tab slide a little; tab switches only cross-fade. */
private fun AnimatedContentTransitionScope<Scene<NavKey>>.transition(forward: Boolean): ContentTransform {
    if (initialState.tab() != targetState.tab()) return fadeIn(tween(150)) togetherWith fadeOut(tween(150))
    val sign = if (forward) 1 else -1
    return (slideInHorizontally(tween(220)) { sign * it / 8 } + fadeIn(tween(220))) togetherWith
        (slideOutHorizontally(tween(220)) { -sign * it / 8 } + fadeOut(tween(120)))
}

/** Opens [route], or returns to it when it is already on the stack, so keys stay unique. */
private fun NavBackStack<NavKey>.open(route: Route) {
    val existing = indexOf(route)
    if (existing < 0) add(route) else while (size > existing + 1) removeAt(lastIndex)
}

/** Shows [next] directly above [anchor], replacing whatever was open there. */
private fun NavBackStack<NavKey>.replaceAbove(anchor: Route, next: Route) {
    val index = indexOf(anchor)
    if (index < 0) return
    while (size > index + 1) removeAt(lastIndex)
    add(next)
}

/** Removes [route] and anything above it. A no-op when it has already gone. */
private fun NavBackStack<NavKey>.pop(route: Route) {
    val index = indexOf(route)
    if (index > 0) while (size > index) removeAt(lastIndex)
}

/** Provides app labels and icons to every screen. */
@Composable
internal fun ProvideAppIdentities(container: AppContainer, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalAppIdentities provides container.apps, content = content)
}
