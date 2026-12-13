package com.weaver.android.traffic

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.weaver.android.R
import com.weaver.model.ConnectionLabel
import com.weaver.traffic.FailureDetail
import com.weaver.traffic.Filter

/** Filters in the order a source's request list offers them. */
internal val requestFilters = listOf(
    Filter.ALL, Filter.JSON, Filter.IMAGES, Filter.WS, Filter.CLIENT_ERROR, Filter.SERVER_ERROR,
    Filter.FAILED, Filter.PASSTHROUGH, Filter.HTTPS, Filter.HTTP, Filter.TCP, Filter.UDP,
)

@Composable
internal fun Filter.title() = when (this) {
    Filter.HTTP, Filter.HTTPS, Filter.JSON, Filter.TCP, Filter.UDP -> name
    Filter.WS -> "WebSocket"
    Filter.IMAGES -> "Images"
    Filter.CLIENT_ERROR -> "4xx"
    Filter.SERVER_ERROR -> "5xx"
    Filter.ALL -> stringResource(R.string.all)
    Filter.PASSTHROUGH -> "Encrypted"
    Filter.FAILED -> stringResource(R.string.failed)
}

@Composable
internal fun ConnectionLabel.title() = when (this) {
    ConnectionLabel.HTTP -> name
    ConnectionLabel.IN_PROGRESS -> stringResource(R.string.connection_in_progress)
    ConnectionLabel.PASSTHROUGH -> stringResource(R.string.passthrough)
    ConnectionLabel.DECRYPTED -> stringResource(R.string.decrypted)
    ConnectionLabel.CA_REJECTED -> stringResource(R.string.ca_rejected)
    ConnectionLabel.SUSPECTED_PINNING -> stringResource(R.string.suspected_pinning)
    ConnectionLabel.PROTOCOL_ERROR -> stringResource(R.string.protocol_error)
    ConnectionLabel.UPSTREAM_CERT_INVALID -> stringResource(R.string.invalid_cert)
    ConnectionLabel.FAILED -> stringResource(R.string.failed)
    ConnectionLabel.QUIC_BLOCKED -> stringResource(R.string.quic_blocked)
    ConnectionLabel.LEARNED_PASSTHROUGH -> stringResource(R.string.learned_passthrough)
    ConnectionLabel.APP_TRUSTS_SYSTEM_ONLY -> stringResource(R.string.app_trusts_system_only)
}

internal fun FailureDetail.explanation() = when (this) {
    FailureDetail.NO_TRANSFER -> R.string.failure_no_transfer
    FailureDetail.SENT_ONLY -> R.string.failure_sent_only
    FailureDetail.RECEIVED_DATA -> R.string.failure_received
    FailureDetail.CERTIFICATE_REJECTED -> R.string.failure_rejected
    FailureDetail.POSSIBLE_PINNING -> R.string.failure_possible_pinning
    FailureDetail.PROTOCOL_ERROR -> R.string.failure_protocol
    FailureDetail.INVALID_SERVER_CERTIFICATE -> R.string.failure_invalid_cert
}
