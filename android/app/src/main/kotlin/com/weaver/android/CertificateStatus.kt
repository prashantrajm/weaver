package com.weaver.android

import androidx.annotation.StringRes
import com.weaver.data.CaPlan
import com.weaver.data.CaResult
import com.weaver.data.CertificateAuthority
import com.weaver.data.CertificatePresence
import com.weaver.data.LocalCertificate
import com.weaver.data.certificatePresence
import com.weaver.data.readLocalCertificate
import java.io.File
import java.security.cert.X509Certificate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.withContext

internal data class CertificateStatus(
    @StringRes val local: Int,
    @StringRes val store: Int? = null,
    val plan: CaPlan? = null,
)

/** Read-only. Nothing is created or replaced until the user asks. */
internal fun certificateStatuses(file: File, authority: CertificateAuthority) = flow {
    emit(CertificateStatus(R.string.cert_checking))
    emit(certificateStatus(readLocalCertificate(file)).copy(plan = authority.inspect()))
}.flowOn(Dispatchers.IO)

/** Returns a string resource when the request failed, or null when the CA is ready. */
internal suspend fun prepareCertificate(authority: CertificateAuthority): Int? = withContext(Dispatchers.IO) {
    when (val result = authority.ensure()) {
        is CaResult.Ready -> null
        is CaResult.Failed -> planMessage(result.plan) ?: R.string.cert_failed
    }
}

internal fun certificateStatus(
    local: LocalCertificate,
    lookup: (X509Certificate) -> CertificatePresence = ::certificatePresence,
): CertificateStatus = when (local) {
    LocalCertificate.Missing -> CertificateStatus(R.string.cert_missing)
    LocalCertificate.Malformed -> CertificateStatus(R.string.cert_malformed)
    LocalCertificate.Unreadable -> CertificateStatus(R.string.cert_unreadable)
    is LocalCertificate.Present -> CertificateStatus(
        when (local.validity) {
            LocalCertificate.Validity.CURRENT -> R.string.cert_current
            LocalCertificate.Validity.EXPIRED -> R.string.cert_expired
            LocalCertificate.Validity.NOT_YET_VALID -> R.string.cert_future
        },
        when (lookup(local.certificate)) {
            CertificatePresence.USER_STORE -> R.string.cert_user
            CertificatePresence.SYSTEM_STORE -> R.string.cert_system
            CertificatePresence.UNKNOWN_STORE -> R.string.cert_unknown
            CertificatePresence.ABSENT -> R.string.cert_absent
            CertificatePresence.UNAVAILABLE, CertificatePresence.NO_LOCAL_CERTIFICATE -> R.string.cert_unavailable
        },
    )
}

/** Extra explanation where the local file status alone does not say why. */
@StringRes
internal fun planMessage(plan: CaPlan): Int? = when (plan) {
    CaPlan.Reuse -> null
    CaPlan.Create -> R.string.cert_create_hint
    is CaPlan.Replace -> when (plan.reason) {
        CaPlan.Reason.MISSING_KEY -> R.string.cert_key_missing
        CaPlan.Reason.MISSING_CERTIFICATE -> R.string.cert_file_missing
        CaPlan.Reason.KEY_MISMATCH -> R.string.cert_key_mismatch
        CaPlan.Reason.DAMAGED_CERTIFICATE, CaPlan.Reason.EXPIRED -> null
    }
    is CaPlan.Blocked -> when (plan.reason) {
        CaPlan.BlockedReason.KEYSTORE_UNAVAILABLE -> R.string.cert_keystore_unavailable
        CaPlan.BlockedReason.STORAGE_UNAVAILABLE -> R.string.cert_storage_unavailable
        CaPlan.BlockedReason.CLOCK_BEFORE_VALIDITY -> R.string.cert_clock
        CaPlan.BlockedReason.UNREADABLE_CERTIFICATE -> null
    }
}
