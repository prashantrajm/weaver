package com.weaver.android.ui.components

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.weaver.android.ui.avatarLetter
import com.weaver.android.ui.theme.LocalSignals

/** An app's launcher icon, or a lettered disc for domains and apps without one. */
@Composable
internal fun SourceAvatar(title: String, packageName: String?, size: Dp = 40.dp) {
    val identity = rememberAppIdentity(packageName)
    val icon = identity?.icon
    if (icon != null) {
        Image(icon, contentDescription = null, modifier = Modifier.size(size).clip(RoundedCornerShape(size / 4)))
    } else {
        Box(
            Modifier.size(size).clip(if (packageName != null) RoundedCornerShape(size / 4) else CircleShape)
                .background(MaterialTheme.colorScheme.secondaryContainer),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                avatarLetter(title),
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.onSecondaryContainer,
            )
        }
    }
}

/** The launcher label when Weaver can see the package, otherwise the package or fallback title. */
@Composable
internal fun appLabel(packageName: String?, fallback: String): String =
    rememberAppIdentity(packageName)?.label ?: fallback

@Composable
internal fun Tag(text: String, container: Color, content: Color, modifier: Modifier = Modifier, mono: Boolean = false) {
    Surface(color = container, contentColor = content, shape = RoundedCornerShape(6.dp), modifier = modifier) {
        Text(
            text,
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
            style = MaterialTheme.typography.labelMedium,
            fontFamily = if (mono) FontFamily.Monospace else null,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
        )
    }
}

/** HTTP method in a fixed-width tonal box so paths line up down a list. */
@Composable
internal fun MethodBadge(method: String) {
    Surface(
        color = MaterialTheme.colorScheme.surfaceContainerHighest,
        contentColor = MaterialTheme.colorScheme.onSurfaceVariant,
        shape = RoundedCornerShape(6.dp),
        modifier = Modifier.widthIn(min = 52.dp),
    ) {
        Text(
            method.take(7),
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 3.dp),
            style = MaterialTheme.typography.labelMedium,
            fontFamily = FontFamily.Monospace,
            fontWeight = FontWeight.Bold,
            textAlign = TextAlign.Center,
            maxLines = 1,
        )
    }
}

/** Response status coloured by class. A missing status means the response is still pending. */
@Composable
internal fun StatusBadge(status: Int?) {
    val signals = LocalSignals.current
    val (container, content) = when (status) {
        null -> signals.neutral to signals.onNeutral
        in 100..299 -> signals.success to signals.onSuccess
        in 300..399 -> signals.redirect to signals.onRedirect
        in 400..499 -> signals.warning to signals.onWarning
        else -> signals.danger to signals.onDanger
    }
    Tag(status?.toString() ?: "…", container, content, mono = true)
}

@Composable
internal fun SectionHeader(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        modifier = modifier.padding(top = 8.dp).semantics { heading() },
        style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.primary,
    )
}

/** A label above a selectable value, for detail screens. */
@Composable
internal fun InfoRow(label: String, value: String, mono: Boolean = false) {
    Column(Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
        Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(
            value,
            style = MaterialTheme.typography.bodyLarge,
            fontFamily = if (mono) FontFamily.Monospace else null,
        )
    }
}

/** A grouped card for settings-style sections. */
@Composable
internal fun SectionCard(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Card(
        modifier = modifier.fillMaxWidth(),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) { content() }
    }
}

/** Callout for warnings and explanations above a list. */
@Composable
internal fun Notice(text: String, tone: NoticeTone = NoticeTone.INFO) {
    val signals = LocalSignals.current
    val (container, content) = when (tone) {
        NoticeTone.INFO -> MaterialTheme.colorScheme.secondaryContainer to MaterialTheme.colorScheme.onSecondaryContainer
        NoticeTone.SUCCESS -> signals.success to signals.onSuccess
        NoticeTone.WARNING -> signals.warning to signals.onWarning
        NoticeTone.ERROR -> signals.danger to signals.onDanger
    }
    Surface(color = container, contentColor = content, shape = RoundedCornerShape(12.dp), modifier = Modifier.fillMaxWidth()) {
        Text(text, Modifier.padding(horizontal = 14.dp, vertical = 10.dp), style = MaterialTheme.typography.bodyMedium)
    }
}

internal enum class NoticeTone { INFO, SUCCESS, WARNING, ERROR }

@Composable
internal fun EmptyState(
    title: String,
    body: String? = null,
    action: String? = null,
    onAction: () -> Unit = {},
) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 32.dp, vertical = 48.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        body?.let {
            Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        }
        if (action != null) FilledTonalButton(onAction) { Text(action) }
    }
}

/** A small dot with a label, for live capture state. */
@Composable
internal fun StatusDot(color: Color, text: String, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(Modifier.size(8.dp).clip(CircleShape).background(color))
        Text(text, style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}
