package com.stillmusic.player

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

val StillBlue: Color
    @Composable get() = MaterialTheme.colorScheme.primary

internal val ScreenGutter = 20.dp
internal val CoverShape = RoundedCornerShape(8.dp)
internal val PlayerPanelShape = RoundedCornerShape(18.dp)

private val darkPalette = darkColorScheme(
    primary = Color(0xFFABC5FF), onPrimary = Color(0xFF142B54),
    primaryContainer = Color(0xFF273E64), onPrimaryContainer = Color(0xFFDCE7FF),
    secondaryContainer = Color(0xFF273347), onSecondaryContainer = Color(0xFFDAE5F8),
    background = Color(0xFF101318), onBackground = Color(0xFFF0F2F7),
    surface = Color(0xFF171C24), onSurface = Color(0xFFF0F2F7),
    surfaceContainer = Color(0xFF1B212C), surfaceContainerHigh = Color(0xFF222A37),
    surfaceVariant = Color(0xFF232B37), onSurfaceVariant = Color(0xFFACB6C6),
    outline = Color(0xFF738094), outlineVariant = Color(0xFF34404F)
)

private val lightPalette = lightColorScheme(
    primary = Color(0xFF315B9D), onPrimary = Color.White,
    primaryContainer = Color(0xFFDDE9FF), onPrimaryContainer = Color(0xFF16355D),
    secondaryContainer = Color(0xFFE1E8F3), onSecondaryContainer = Color(0xFF273A54),
    background = Color(0xFFF7F8FA), onBackground = Color(0xFF18202D),
    surface = Color.White, onSurface = Color(0xFF18202D),
    surfaceContainer = Color(0xFFEDF1F7), surfaceContainerHigh = Color(0xFFE8EDF5),
    surfaceVariant = Color(0xFFE9EDF4), onSurfaceVariant = Color(0xFF526074),
    outline = Color(0xFF68788C), outlineVariant = Color(0xFFD8DFEA)
)

private val stillTypography = Typography(
    headlineLarge = TextStyle(fontSize = 34.sp, lineHeight = 40.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-1.1).sp),
    headlineSmall = TextStyle(fontSize = 25.sp, lineHeight = 31.sp, fontWeight = FontWeight.SemiBold, letterSpacing = (-.45).sp),
    titleLarge = TextStyle(fontSize = 21.sp, lineHeight = 27.sp, fontWeight = FontWeight.SemiBold),
    titleMedium = TextStyle(fontSize = 16.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold),
    bodyLarge = TextStyle(fontSize = 16.sp, lineHeight = 24.sp),
    bodyMedium = TextStyle(fontSize = 14.sp, lineHeight = 20.sp),
    bodySmall = TextStyle(fontSize = 12.sp, lineHeight = 17.sp),
    labelLarge = TextStyle(fontSize = 14.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold),
    labelMedium = TextStyle(fontSize = 12.sp, lineHeight = 17.sp, fontWeight = FontWeight.Medium)
)

@Composable fun StillTheme(dark: Boolean, content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = if (dark) darkPalette else lightPalette,
        typography = stillTypography,
        shapes = Shapes(small = CoverShape, medium = RoundedCornerShape(14.dp), large = PlayerPanelShape),
        content = content
    )
}
