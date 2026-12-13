package com.weaver.android

import android.content.Context
import androidx.annotation.StringRes
import com.weaver.data.CertificatePresence
import com.weaver.data.LocalCertificate
import com.weaver.data.certificatePresence
import com.weaver.data.readLocalCertificate
import java.security.cert.X509Certificate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn

internal data class CertificateStatus(
    @StringRes val local: Int,
    @StringRes val store: Int? = null,
)

internal fun certificateStatuses(context: Context) = flow {
    emit(CertificateStatus(R.string.cert_checking))
    val local = readLocalCertificate(context.noBackupFilesDir.resolve("public.der"))
    emit(certificateStatus(local))
}.flowOn(Dispatchers.IO)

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
