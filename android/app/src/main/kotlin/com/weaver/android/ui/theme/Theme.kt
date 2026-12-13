package com.weaver.android.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import com.weaver.android.Appearance

/** Status colours that read the same in every scheme, so 2xx/4xx/5xx stay recognisable. */
@Immutable
internal data class SignalColors(
    val success: Color,
    val onSuccess: Color,
    val redirect: Color,
    val onRedirect: Color,
    val warning: Color,
    val onWarning: Color,
    val danger: Color,
    val onDanger: Color,
    val neutral: Color,
    val onNeutral: Color,
)

private val lightSignals = SignalColors(
    success = Color(0xFFD7F5DD), onSuccess = Color(0xFF0B5A23),
    redirect = Color(0xFFDCE7FF), onRedirect = Color(0xFF173E8C),
    warning = Color(0xFFFFE8C2), onWarning = Color(0xFF7A4100),
    danger = Color(0xFFFFDAD6), onDanger = Color(0xFF8C1D18),
    neutral = Color(0xFFE6E8EC), onNeutral = Color(0xFF41474F),
)

private val darkSignals = SignalColors(
    success = Color(0xFF16402A), onSuccess = Color(0xFF9BE3AE),
    redirect = Color(0xFF1E3260), onRedirect = Color(0xFFB4C9FF),
    warning = Color(0xFF4A3110), onWarning = Color(0xFFFFCB80),
    danger = Color(0xFF5C1A17), onDanger = Color(0xFFFFB4AB),
    neutral = Color(0xFF2E3238), onNeutral = Color(0xFFC3C7CF),
)

internal val LocalSignals = staticCompositionLocalOf { lightSignals }

/** A deep teal brand used where the device has no wallpaper colours (Android 11 and lower). */
private val lightBrand = lightColorScheme(
    primary = Color(0xFF006A62), onPrimary = Color.White,
    primaryContainer = Color(0xFF9EF2E6), onPrimaryContainer = Color(0xFF00201D),
    secondary = Color(0xFF4A635F), secondaryContainer = Color(0xFFCCE8E3),
    tertiary = Color(0xFF456179), tertiaryContainer = Color(0xFFCCE5FF),
)

private val darkBrand = darkColorScheme(
    primary = Color(0xFF82D5CA), onPrimary = Color(0xFF003732),
    primaryContainer = Color(0xFF005049), onPrimaryContainer = Color(0xFF9EF2E6),
    secondary = Color(0xFFB1CCC7), secondaryContainer = Color(0xFF324B47),
    tertiary = Color(0xFFADCAE5), tertiaryContainer = Color(0xFF2D4960),
)

@Composable
internal fun WeaverTheme(appearance: Appearance, content: @Composable () -> Unit) {
    val dark = when (appearance) {
        Appearance.System -> isSystemInDarkTheme()
        Appearance.Light -> false
        Appearance.Dark -> true
    }
    val context = LocalContext.current
    val scheme: ColorScheme = when {
        Build.VERSION.SDK_INT >= 31 -> if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        dark -> darkBrand
        else -> lightBrand
    }
    CompositionLocalProvider(LocalSignals provides if (dark) darkSignals else lightSignals) {
        MaterialTheme(colorScheme = scheme, content = content)
    }
}
