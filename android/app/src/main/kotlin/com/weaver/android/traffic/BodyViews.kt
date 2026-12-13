package com.weaver.android.traffic

import androidx.compose.foundation.Image
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.weaver.android.BodyDetail
import com.weaver.android.BodyMode
import com.weaver.android.R
import com.weaver.android.describeBody
import com.weaver.data.SocketMessage
import com.weaver.traffic.BodyPreview
import com.weaver.traffic.headerPairs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Headers as a name/value table. Each header is one selectable line pair. */
@Composable
internal fun HeaderTable(headers: String?, empty: String = "No headers") {
    val pairs = remember(headers) { headerPairs(headers) }
    if (pairs.isEmpty()) {
        Text(empty, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        return
    }
    SelectionContainer {
        Column {
            pairs.forEachIndexed { index, (name, value) ->
                if (index > 0) HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                Column(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                    if (name.isNotEmpty()) Text(
                        name, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold,
                        color = MaterialTheme.colorScheme.primary,
                    )
                    Text(value.ifEmpty { "—" }, style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace)
                }
            }
        }
    }
}

/** A captured body with Raw, Formatted, Hex and Image views where they apply. */
@Composable
internal fun BodyView(key: Long, response: Boolean, headers: String?, total: Long, load: suspend () -> ByteArray?) {
    val preview by produceState<BodyDetail?>(null, key, response, total, headers) {
        val bytes = load()
        value = withContext(Dispatchers.Default) { describeBody(bytes, headers, total) }
    }
    var mode by rememberSaveable(key, response) { mutableStateOf(BodyMode.RAW) }
    val detail = preview
    if (detail == null) {
        Text(stringResource(R.string.loading_body), style = MaterialTheme.typography.bodySmall)
        return
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (detail.modes.size > 1) Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            detail.modes.forEach { option -> FilterChip(option == mode, { mode = option }, { Text(option.title) }) }
        }
        when {
            mode == BodyMode.IMAGE && detail.bitmap != null -> Image(
                detail.bitmap.asImageBitmap(), "Captured image", Modifier.fillMaxWidth().heightIn(max = 360.dp),
            )
            mode == BodyMode.HEX && detail.hex != null -> Code(detail.hex)
            mode == BodyMode.PRETTY && detail.formatted != null -> Code(detail.formatted)
            else -> RawBody(detail.raw, total)
        }
    }
}

@Composable
private fun RawBody(body: BodyPreview, total: Long) {
    when (body) {
        BodyPreview.Empty -> Text(stringResource(R.string.empty_body), style = MaterialTheme.typography.bodySmall)
        is BodyPreview.Binary -> Text(stringResource(R.string.binary_body, body.size), style = MaterialTheme.typography.bodySmall)
        is BodyPreview.Unsupported -> Text(stringResource(R.string.encoded_body, body.encoding), style = MaterialTheme.typography.bodySmall)
        is BodyPreview.Text -> {
            Code(body.text)
            if (body.partial) Text(stringResource(R.string.partial_body, total), style = MaterialTheme.typography.labelSmall)
        }
    }
}

/** Monospace text on a tinted panel, selectable, scrolling sideways for long lines. */
@Composable
internal fun Code(text: String) {
    Surface(color = MaterialTheme.colorScheme.surfaceContainerHigh, shape = RoundedCornerShape(10.dp), modifier = Modifier.fillMaxWidth()) {
        SelectionContainer {
            Text(
                text,
                modifier = Modifier.horizontalScroll(rememberScrollState()).padding(12.dp),
                style = MaterialTheme.typography.bodySmall,
                fontFamily = FontFamily.Monospace,
            )
        }
    }
}

/** WebSocket messages on an upgraded exchange, oldest first, with a manual refresh. */
@Composable
internal fun MessageList(key: Long, load: suspend () -> List<SocketMessage>) {
    var refresh by remember { mutableIntStateOf(0) }
    val messages by produceState<List<SocketMessage>?>(null, key, refresh) { value = load() }
    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(
            stringResource(R.string.messages, messages?.size ?: 0),
            style = MaterialTheme.typography.titleSmall, modifier = Modifier.weight(1f),
        )
        TextButton({ refresh++ }) { Text(stringResource(R.string.refresh)) }
    }
    messages?.forEach { message ->
        val arrow = if (message.fromApp) "→" else "←"
        val text = when (message.opcode) {
            1 -> message.payload.decodeToString() + if (message.payload.size < message.size) " …" else ""
            8 -> stringResource(R.string.socket_closed)
            else -> stringResource(R.string.binary_body, message.size)
        }
        Text("$arrow $text", style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace)
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    }
}
