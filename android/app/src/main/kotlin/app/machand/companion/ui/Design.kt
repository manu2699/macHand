package app.machand.companion.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.foundation.Image
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.composed
import androidx.compose.ui.graphics.graphicsLayer
import kotlin.math.hypot
import kotlin.math.max

// ---------------------------------------------------------------------------------------------
// Tokens. docs/design/android-tokens.md is the readable version of this.
// ---------------------------------------------------------------------------------------------

@Immutable
class Tokens(
    val dark: Boolean,
    val backdropBase: Color, val backdropEnd: Color?,
    val text: Color, val secondary: Color,
    val primary: Color, val gradientEnd: Color,
    val glassFill: Color, val glassBorder: Color, val glassShadow: Color,
    val track: Color, val outline: Color,
    val okBg: Color, val okFg: Color,
    val idleBg: Color, val idleFg: Color,
    val errBg: Color, val errFg: Color,
    val infoBg: Color, val infoFg: Color,
    val tonalBg: Color, val tonalFg: Color,
    val stepBg: Color, val stepFg: Color,
    val switchOn: Color, val switchOff: Color,
    val searchBg: Color,
    val tabBorder: Color, val tabInactive: Color,
    val dotInactive: Color,
    val amber: Color,
    val divider: Color,
) {
    val gradient: Brush get() = Brush.linearGradient(listOf(primary, gradientEnd), start = Offset.Zero, end = Offset.Infinite)
}

private val Light = Tokens(
    dark = false, backdropBase = Color(0xFFF3F4FB), backdropEnd = null,
    text = Color(0xFF1B1B1F), secondary = Color(0xFF5F6068),
    primary = Color(0xFF0A6CF0), gradientEnd = Color(0xFF6A5CFF),
    glassFill = Color.White.copy(alpha = .6f), glassBorder = Color.White.copy(alpha = .8f), glassShadow = Color(0xFF3C468C).copy(alpha = .10f),
    track = Color(0xFFE1E2EC), outline = Color(0xFFC9CAD2),
    okBg = Color(0xFFDFF3E6), okFg = Color(0xFF14592F),
    idleBg = Color(0xFFECECF2), idleFg = Color(0xFF44464F),
    errBg = Color(0xFFFDE8E6), errFg = Color(0xFF8C1D18),
    infoBg = Color(0xFFE8EEFB), infoFg = Color(0xFF2B3A55),
    tonalBg = Color(0xFFE1EBFD), tonalFg = Color(0xFF0B4BB3),
    stepBg = Color(0xFFDBE6FB), stepFg = Color(0xFF0B4BB3),
    switchOn = Color(0xFF34C759), switchOff = Color(0xFFE9E9EB),
    searchBg = Color(0xFFECECF2),
    tabBorder = Color(0xFFE4E4EA), tabInactive = Color(0xFF8E8E93),
    dotInactive = Color(0xFFC6C7D0), amber = Color(0xFFB25E00),
    divider = Color(0xFF1B1B1F).copy(alpha = .08f),
)

private val Dark = Tokens(
    dark = true, backdropBase = Color(0xFF0F0F12), backdropEnd = Color.Black,
    text = Color(0xFFE6E6EA), secondary = Color(0xFFB0B1B9),
    primary = Color(0xFF3B82F7), gradientEnd = Color(0xFF7D72FF),
    glassFill = Color.White.copy(alpha = .07f), glassBorder = Color.White.copy(alpha = .12f), glassShadow = Color.Black.copy(alpha = .35f),
    track = Color(0xFF3A3B42), outline = Color(0xFF4A4B52),
    okBg = Color(0xFF1D3B2A), okFg = Color(0xFF8FDEA9),
    idleBg = Color(0xFF2F3036), idleFg = Color(0xFFC9CAD4),
    errBg = Color(0xFF4A2220), errFg = Color(0xFFFFB4AB),
    infoBg = Color(0xFF26324D), infoFg = Color(0xFFC5D6F5),
    tonalBg = Color(0xFF27395E), tonalFg = Color(0xFFA9C7FF),
    stepBg = Color(0xFF2A4170), stepFg = Color(0xFFA9C7FF),
    switchOn = Color(0xFF34C759), switchOff = Color(0xFF39393D),
    searchBg = Color(0xFF2F3036),
    tabBorder = Color(0xFF34353A), tabInactive = Color(0xFF8E8E93),
    dotInactive = Color(0xFF4A4B52), amber = Color(0xFFFFB04A),
    divider = Color.White.copy(alpha = .08f),
)

val LocalTokens = compositionLocalOf { Light }

object Design {
    val t: Tokens @Composable @ReadOnlyComposable get() = LocalTokens.current
    val Orange = Color(0xFFFF9F0A)
    val StorageGreen = Color(0xFF5F8F3A)
    val Grey = Color(0xFFAEAEB2)
    val ButtonShape = RoundedCornerShape(12.dp)
    val ChipShape = RoundedCornerShape(8.dp)
    val CardShape = RoundedCornerShape(16.dp)
    val ListCardShape = RoundedCornerShape(20.dp)
    val SheetShape = RoundedCornerShape(24.dp)
    const val Tracking = -0.015f // em
}

@Composable
fun MachandTheme(content: @Composable () -> Unit) {
    val t = if (isSystemInDarkTheme()) Dark else Light
    val scheme = if (t.dark) {
        darkColorScheme(primary = t.primary, onPrimary = Color.White, background = t.backdropBase, onBackground = t.text, surface = t.backdropBase, onSurface = t.text, onSurfaceVariant = t.secondary, outlineVariant = t.outline)
    } else {
        lightColorScheme(primary = t.primary, onPrimary = Color.White, background = t.backdropBase, onBackground = t.text, surface = t.backdropBase, onSurface = t.text, onSurfaceVariant = t.secondary, outlineVariant = t.outline)
    }
    CompositionLocalProvider(LocalTokens provides t) { MaterialTheme(colorScheme = scheme, content = content) }
}

// ---------------------------------------------------------------------------------------------
// Text styles
// ---------------------------------------------------------------------------------------------

private fun style(size: Float, weight: Int, line: Float? = null, tracking: Boolean = false) = TextStyle(
    fontSize = size.sp, fontWeight = FontWeight(weight),
    lineHeight = if (line != null) (size * line).sp else TextStyle.Default.lineHeight,
    letterSpacing = if (tracking) (size * Design.Tracking).sp else TextStyle.Default.letterSpacing,
)

object Type {
    val ScreenTitle = style(24f, 600, tracking = true)
    val Header = style(19f, 600, tracking = true)
    val Hero = style(22f, 600, 1.25f, tracking = true)
    val DialogTitle = style(18f, 600, tracking = true)
    val Title = style(14.5f, 500)
    val Note = style(12.5f, 400, 1.35f)
    val Body = style(14f, 400, 1.45f)
    val Row = style(16f, 400)
    val Section = style(13f, 500)
    val Chip = style(12f, 500)
    val Filter = style(13f, 500)
    val Tab = style(10.5f, 500)
}

@Composable
fun UiText(text: String, style: TextStyle, modifier: Modifier = Modifier, color: Color = Design.t.text, align: TextAlign? = null) =
    Text(text, modifier, color = color, style = style, textAlign = align)

// ---------------------------------------------------------------------------------------------
// Backdrop and glass
// ---------------------------------------------------------------------------------------------

private fun DrawScope.glow(cx: Float, cy: Float, color: Color, pct: Float) {
    val center = Offset(size.width * cx, size.height * cy)
    val far = max(max(hypot(center.x, center.y), hypot(size.width - center.x, center.y)), max(hypot(center.x, size.height - center.y), hypot(size.width - center.x, size.height - center.y)))
    drawRect(Brush.radialGradient(listOf(color, color.copy(alpha = 0f)), center = center, radius = far * pct))
}

/** The page behind everything: soft glows on a quiet base (light) or near-black with grey glows (dark). */
@Composable
fun Backdrop(modifier: Modifier = Modifier.fillMaxSize(), content: @Composable () -> Unit) {
    val t = Design.t
    Box(
        modifier.drawBehind {
            if (t.dark) {
                drawRect(Brush.linearGradient(listOf(t.backdropBase, t.backdropEnd!!), start = Offset(size.width * .17f, 0f), end = Offset(size.width * .83f, size.height)))
                // Later layers sit under earlier ones in CSS, so draw in reverse.
                glow(.90f, 1.00f, Color(0xFF1D1D22), .55f)
                glow(.15f, .06f, Color(0xFF2A2A30), .48f)
            } else {
                drawRect(t.backdropBase)
                glow(.20f, .95f, Color(0xFFFFD9E8), .45f)
                glow(.95f, .22f, Color(0xFFE6D4FF), .42f)
                glow(.10f, .08f, Color(0xFFCFE0FF), .45f)
            }
        },
    ) { content() }
}

/** Frosted card. Android cannot blur what is behind it cheaply, so: translucent fill, hairline border, soft shadow. */
@Composable
fun Glass(
    modifier: Modifier = Modifier, shape: Shape = Design.CardShape,
    padding: Dp = 16.dp, onClick: (() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit,
) {
    val t = Design.t
    val source = remember { MutableInteractionSource() }
    val base = modifier
        .staggered()
        .fillMaxWidth()
        .then(if (onClick != null) Modifier.pressScale(source) else Modifier)
        .shadow(30.dp, shape, ambientColor = t.glassShadow, spotColor = t.glassShadow)
        .clip(shape)
        .background(t.glassFill)
        .border(1.dp, t.glassBorder, shape)
    val m = if (onClick != null) base.clickable(interactionSource = source, indication = androidx.compose.foundation.LocalIndication.current, onClick = onClick) else base
    Column(m.animateContentSize(spring(stiffness = Spring.StiffnessMediumLow)).padding(padding), content = content)
}

// ---------------------------------------------------------------------------------------------
// Icons (lucide paths from the design boards, 24 grid, round caps)
// ---------------------------------------------------------------------------------------------

private fun icon(name: String, width: Float, vararg paths: String): ImageVector {
    val b = ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f)
    paths.forEach { p ->
        b.addPath(
            PathParser().parsePathString(p).toNodes(), stroke = SolidColor(Color.Black), strokeLineWidth = width,
            strokeLineCap = StrokeCap.Round, strokeLineJoin = StrokeJoin.Round,
        )
    }
    return b.build()
}

object Icons {
    val Laptop = icon("laptop", 1.9f, "M5 4h14a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z", "M2 20h20")
    val Gear = icon(
        "gear", 1.8f, "M15 12a3 3 0 1 1-6 0a3 3 0 1 1 6 0z",
        "M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06A1.65 1.65 0 0 0 4.68 15a1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06A1.65 1.65 0 0 0 9 4.68a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06A1.65 1.65 0 0 0 19.4 9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z",
    )
    val Transfer = icon("transfer", 1.9f, "m17 3 4 4-4 4", "M3 7h18", "m7 21-4-4 4-4", "M21 17H3")
    val Folder = icon("folder", 1.9f, "M20 20a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-7.9a2 2 0 0 1-1.69-.9L9.6 3.9A2 2 0 0 0 7.93 3H4a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2Z")
    val Check = icon("check", 2.4f, "M20 6 9 17l-5-5")
    val Warning = icon("warning", 1.8f, "m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3", "M12 9v4", "M12 17h.01")
    val Bell = icon("bell", 1.9f, "M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9", "M10.3 21a1.94 1.94 0 0 0 3.4 0")
    val ChevronRight = icon("chevron-right", 1.8f, "m9 18 6-6-6-6")
    val ChevronLeft = icon("chevron-left", 1.8f, "m15 18-6-6 6-6")
    val Home = icon("home", 1.7f, "m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z", "M9 22V12h6v10")
    val Grid = icon("grid", 1.7f, "M3 3h7v7H3z", "M14 3h7v7h-7z", "M14 14h7v7h-7z", "M3 14h7v7H3z")
    val Search = icon("search", 1.8f, "M19 11a8 8 0 1 1-16 0a8 8 0 1 1 16 0z", "m21 21-4.3-4.3")
    val Info = icon("info", 1.8f, "M22 12a10 10 0 1 1-20 0a10 10 0 1 1 20 0z", "M12 16v-4", "M12 8h.01")
    val Clipboard = icon("clipboard", 1.8f, "M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2", "M9 2h6a1 1 0 0 1 1 1v2a1 1 0 0 1-1 1H9a1 1 0 0 1-1-1V3a1 1 0 0 1 1-1z")
    val Send = icon("send", 1.8f, "m22 2-7 20-4-9-9-4Z", "M22 2 11 13")
    val ArrowUp = icon("arrow-up", 1.8f, "M12 19V5", "m5 12 7-7 7 7")
    val ArrowDown = icon("arrow-down", 1.8f, "M12 5v14", "m19 12-7 7-7-7")
    val Link = icon("link", 1.8f, "M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71", "M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71")
    val Image = icon("image", 1.8f, "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z", "M11 9a2 2 0 1 1-4 0a2 2 0 1 1 4 0z", "m21 15-3.1-3.1a2 2 0 0 0-2.8 0L6 21")
    val Lock = icon("lock", 1.8f, "M5 11h14a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2z", "M7 11V7a5 5 0 0 1 10 0v4")
}

@Composable
fun Glyph(icon: ImageVector, tint: Color, size: Dp = 24.dp, modifier: Modifier = Modifier) {
    val painter: Painter = rememberVectorPainter(icon)
    Image(painter, null, modifier.size(size), colorFilter = ColorFilter.tint(tint))
}

// ---------------------------------------------------------------------------------------------
// Components
// ---------------------------------------------------------------------------------------------

/** Icon tile: white glyph on the brand gradient, or on a flat colour. */
@Composable
fun Tile(icon: ImageVector, size: Dp = 44.dp, radius: Dp = 11.dp, glyph: Dp = 22.dp, color: Color? = null) {
    val t = Design.t
    val shape = RoundedCornerShape(radius)
    Box(
        Modifier.size(size).clip(shape).then(if (color != null) Modifier.background(color) else Modifier.background(t.gradient)),
        contentAlignment = Alignment.Center,
    ) { Glyph(icon, Color.White, glyph) }
}

enum class ChipKind { Ok, Idle, Error }

@Composable
fun Chip(text: String, kind: ChipKind = ChipKind.Ok) {
    val t = Design.t
    val (bg, fg) = when (kind) { ChipKind.Ok -> t.okBg to t.okFg; ChipKind.Idle -> t.idleBg to t.idleFg; ChipKind.Error -> t.errBg to t.errFg }
    Text(
        text, style = Type.Chip, color = fg,
        modifier = Modifier.clip(Design.ChipShape).background(bg).padding(horizontal = 10.dp, vertical = 3.dp),
    )
}

@Composable
private fun ButtonBase(
    text: String, onClick: () -> Unit, modifier: Modifier, icon: ImageVector?, fg: Color,
    bg: Modifier, border: BorderStroke? = null, enabled: Boolean = true,
) {
    val source = remember { MutableInteractionSource() }
    Row(
        modifier.pressScale(source, .96f).height(44.dp).clip(Design.ButtonShape).then(bg)
            .then(if (border != null) Modifier.border(border, Design.ButtonShape) else Modifier)
            .clickable(interactionSource = source, indication = androidx.compose.foundation.LocalIndication.current, enabled = enabled, onClick = onClick)
            .padding(horizontal = 20.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) Glyph(icon, fg, 18.dp)
        Text(text, style = Type.Title, color = if (enabled) fg else fg.copy(alpha = .5f))
    }
}

@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier.fillMaxWidth(), icon: ImageVector? = null, enabled: Boolean = true, onClick: () -> Unit) =
    ButtonBase(text, onClick, modifier, icon, Color.White, Modifier.background(Design.t.gradient), enabled = enabled)

@Composable
fun OutlinedButton(text: String, modifier: Modifier = Modifier.fillMaxWidth(), onClick: () -> Unit) =
    ButtonBase(text, onClick, modifier, null, Design.t.primary, Modifier, BorderStroke(1.dp, Design.t.outline))

@Composable
fun TonalButton(text: String, modifier: Modifier = Modifier.fillMaxWidth(), icon: ImageVector? = null, onClick: () -> Unit) =
    ButtonBase(text, onClick, modifier, icon, Design.t.tonalFg, Modifier.background(Design.t.tonalBg))

/** A quiet text action: primary colour, no container. */
@Composable
fun TextAction(text: String, modifier: Modifier = Modifier, color: Color = Design.t.primary, onClick: () -> Unit) =
    Text(
        text, style = Type.Title, color = color,
        modifier = modifier.clip(Design.ButtonShape).clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 12.dp),
    )

@Composable
fun Switch(checked: Boolean, onChange: ((Boolean) -> Unit)?, enabled: Boolean = true) {
    val t = Design.t
    val shape = RoundedCornerShape(16.dp)
    val track by animateColorAsState(if (checked) t.switchOn else t.switchOff, tween(220), label = "switch-track")
    val x by animateDpAsState(if (checked) 22.dp else 2.dp, spring(dampingRatio = .62f, stiffness = Spring.StiffnessMediumLow), label = "switch-thumb")
    Box(
        Modifier.alpha(if (enabled) 1f else .5f).size(51.dp, 31.dp).clip(shape).background(track)
            .then(if (onChange != null && enabled) Modifier.clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { onChange(!checked) } else Modifier),
    ) {
        Box(
            Modifier.padding(start = x, top = 2.dp).size(27.dp)
                .shadow(2.dp, CircleShape, ambientColor = Color.Black.copy(alpha = .25f), spotColor = Color.Black.copy(alpha = .25f))
                .clip(CircleShape).background(Color(0xFFFEFEFE)),
        )
    }
}

@Composable
fun ProgressBar(fraction: Float, color: Color = Design.t.primary, modifier: Modifier = Modifier) {
    val t = Design.t
    val f by animateFloatAsState(fraction.coerceIn(0f, 1f), tween(600, easing = FastOutSlowInEasing), label = "progress")
    Box(modifier.fillMaxWidth().height(8.dp).clip(RoundedCornerShape(4.dp)).background(t.track)) {
        Box(Modifier.fillMaxSize().drawBehind { drawRoundRect(color, size = size.copy(width = size.width * f), cornerRadius = androidx.compose.ui.geometry.CornerRadius(4.dp.toPx())) })
    }
}

/** The blue note box ("Android will open…"). */
@Composable
fun InfoBanner(text: String, icon: ImageVector? = null, modifier: Modifier = Modifier) {
    val t = Design.t
    Row(
        modifier.staggered().fillMaxWidth().clip(Design.CardShape).background(t.infoBg).padding(14.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Top,
    ) {
        if (icon != null) Glyph(icon, t.primary, 20.dp)
        Text(text, style = Type.Note.copy(lineHeight = (12.5f * 1.45f).sp), color = t.infoFg)
    }
}

/** Red-tinted card for something that stopped working. */
@Composable
fun ErrorCard(title: String, text: String, content: @Composable ColumnScope.() -> Unit = {}) {
    val t = Design.t
    Column(Modifier.staggered().fillMaxWidth().clip(Design.ListCardShape).background(t.errBg).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            Glyph(Icons.Warning, t.errFg, 22.dp)
            Column {
                Text(title, style = Type.Title, color = t.errFg)
                Text(text, style = Type.Note.copy(lineHeight = (12.5f * 1.4f).sp), color = t.errFg, modifier = Modifier.padding(top = 2.dp))
            }
        }
        content()
    }
}

/** Green status banner ("Active · 14 of 52 apps"). */
@Composable
fun StatusBanner(text: String, ok: Boolean = true) {
    val t = Design.t
    val bg = if (ok) t.okBg else t.idleBg
    val fg = if (ok) t.okFg else t.idleFg
    Row(
        Modifier.staggered().fillMaxWidth().animateContentSize().clip(RoundedCornerShape(14.dp)).background(bg).padding(horizontal = 14.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (ok) Glyph(Icons.Check, fg, 16.dp)
        Text(text, style = Type.Note, color = fg)
    }
}

/** Row inside a Glass card: tile, title and subtitle, then a trailing slot. */
@Composable
fun TileRow(
    icon: ImageVector, title: String, subtitle: String, tileColor: Color? = null, subtitleColor: Color = Design.t.secondary,
    onClick: (() -> Unit)? = null, trailing: @Composable RowScope.() -> Unit = {},
) {
    Row(
        Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier),
        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Tile(icon, color = tileColor)
        Column(Modifier.weight(1f)) {
            Text(title, style = Type.Title, color = Design.t.text)
            Text(subtitle, style = Type.Note, color = subtitleColor, modifier = Modifier.padding(top = 2.dp))
        }
        trailing()
    }
}

@Composable
fun Checklist(items: List<String>) {
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        items.forEach {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                Glyph(Icons.Check, Design.t.primary, 20.dp)
                Text(it, style = Type.Body.copy(lineHeight = (14f * 1.4f).sp), color = Design.t.text)
            }
        }
    }
}

@Composable
fun PagerDots(count: Int, active: Int) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
        repeat(count) {
            val w by animateDpAsState(if (it == active) 24.dp else 8.dp, spring(dampingRatio = .7f, stiffness = Spring.StiffnessLow), label = "dot")
            val c by animateColorAsState(if (it == active) Design.t.primary else Design.t.dotInactive, tween(300), label = "dot-color")
            Box(Modifier.size(w, 8.dp).clip(RoundedCornerShape(4.dp)).background(c))
        }
    }
}

@Composable
fun StepBadge(n: Int) {
    Box(Modifier.size(26.dp).clip(CircleShape).background(Design.t.stepBg), contentAlignment = Alignment.Center) {
        Text("$n", style = Type.Filter, color = Design.t.stepFg)
    }
}

@Composable
fun SectionLabel(text: String) =
    Text(text.uppercase(), style = Type.Section, color = Design.t.secondary, modifier = Modifier.staggered().padding(start = 4.dp, top = 10.dp))

/** Back arrow and title, used by pushed pages. */
@Composable
fun PageHeader(title: String, back: (() -> Unit)? = null, trailing: @Composable RowScope.() -> Unit = {}) {
    Row(Modifier.fillMaxWidth().height(64.dp), verticalAlignment = Alignment.CenterVertically) {
        if (back != null) Glyph(Icons.ChevronLeft, Design.t.text, 24.dp, Modifier.clip(CircleShape).clickable(onClick = back).padding(end = 8.dp))
        Text(title, style = Type.Header, color = Design.t.text, modifier = Modifier.weight(1f))
        trailing()
    }
}

@Composable
fun FilterChip(text: String, selected: Boolean, onClick: () -> Unit) {
    val t = Design.t
    val m = if (selected) Modifier.background(t.stepBg) else Modifier.border(1.dp, t.outline, Design.ChipShape)
    Text(
        text, style = Type.Filter, color = if (selected) t.stepFg else t.idleFg,
        modifier = Modifier.clip(Design.ChipShape).then(m).clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 6.dp),
    )
}

@Composable
fun SearchPill(value: String, onChange: (String) -> Unit) {
    val t = Design.t
    Row(
        Modifier.fillMaxWidth().height(48.dp).clip(RoundedCornerShape(24.dp)).background(t.searchBg).padding(horizontal = 18.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Glyph(Icons.Search, t.secondary, 20.dp)
        Box(Modifier.weight(1f)) {
            if (value.isEmpty()) Text("Search apps", style = Type.Body, color = t.secondary)
            androidx.compose.foundation.text.BasicTextField(
                value, onChange, singleLine = true, textStyle = Type.Body.copy(color = t.text),
                cursorBrush = SolidColor(t.primary), modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

enum class Tab(val label: String, val icon: ImageVector) { Home("Home", Icons.Home), MacDrop("macDrop", Icons.Send), Clipboard("Clipboard", Icons.Clipboard) }

/** Height of the floating [TabBar] plus the gap below it: content scrolls this far clear of it (the nav bar is added). */
val TabBarClearance = 72.dp + 12.dp

/**
 * A floating pill, inset from the screen edges: translucent glass, hairline border, soft shadow. The selected tab
 * sits in its own inner pill, which springs from tab to tab.
 */
@Composable
fun TabBar(selected: Tab, onSelect: (Tab) -> Unit) {
    val t = Design.t
    val outer = RoundedCornerShape(36.dp)
    val inner = RoundedCornerShape(28.dp)
    val index = Tab.entries.indexOf(selected)
    // The bar is a touch more opaque than a card: it floats over scrolling content.
    val fill = if (t.dark) Color(0xFF1C1C21).copy(alpha = .95f) else Color.White.copy(alpha = .96f)
    val pillFill = if (t.dark) Color.White.copy(alpha = .13f) else Color.White
    val pillBorder = if (t.dark) Color.White.copy(alpha = .10f) else Color(0xFF3C468C).copy(alpha = .06f)
    Box(
        Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.navigationBars).padding(start = 16.dp, end = 16.dp, bottom = 12.dp)
            .shadow(28.dp, outer, ambientColor = t.glassShadow, spotColor = t.glassShadow)
            .clip(outer).background(fill).border(1.dp, t.glassBorder, outer)
            .height(72.dp).padding(6.dp),
    ) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val slot = maxWidth / Tab.entries.size
            val x by animateDpAsState(slot * index, spring(dampingRatio = .72f, stiffness = Spring.StiffnessMediumLow), label = "tab-pill")
            Box(
                Modifier.offset(x = x).width(slot).fillMaxHeight()
                    .shadow(if (t.dark) 0.dp else 10.dp, inner, ambientColor = t.glassShadow, spotColor = t.glassShadow)
                    .clip(inner).background(pillFill).border(1.dp, pillBorder, inner),
            )
            Row(Modifier.fillMaxSize()) {
                Tab.entries.forEach { tab ->
                    val on = tab == selected
                    val c by animateColorAsState(if (on) t.primary else t.tabInactive, tween(220), label = "tab")
                    val lift by animateFloatAsState(if (on) 1.08f else 1f, spring(dampingRatio = .45f, stiffness = Spring.StiffnessMedium), label = "tab-lift")
                    Column(
                        Modifier.weight(1f).fillMaxHeight().clip(inner)
                            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { onSelect(tab) },
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(3.dp, Alignment.CenterVertically),
                    ) {
                        Glyph(tab.icon, c, 24.dp, Modifier.graphicsLayer { scaleX = lift; scaleY = lift })
                        Text(tab.label, style = Type.Tab, color = c, fontWeight = if (on) FontWeight.Bold else FontWeight.Medium)
                    }
                }
            }
        }
    }
}

/** The gear at the top right of each top-level tab: opens Settings. */
@Composable
fun SettingsGear(onClick: () -> Unit) {
    val t = Design.t
    val source = remember { MutableInteractionSource() }
    Box(
        Modifier.size(44.dp).pressScale(source, .88f).clip(CircleShape)
            .clickable(interactionSource = source, indication = androidx.compose.foundation.LocalIndication.current, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) { Glyph(Icons.Gear, t.secondary, 24.dp) }
}

@Composable
fun Spacer(h: Dp) = Spacer(Modifier.height(h))

@Composable
fun HSpacer(w: Dp) = Spacer(Modifier.width(w))

// ---------------------------------------------------------------------------------------------
// Motion. Short, springy, never in the way; Android's animator scale (Remove animations) turns it all off.
// ---------------------------------------------------------------------------------------------

object Motion {
    /** Each card on a page arrives this much after the one above it. */
    const val StaggerMs = 45
    const val EnterMs = 320
}

/** Shrinks a touch while pressed, springs back on release. */
fun Modifier.pressScale(source: MutableInteractionSource, pressed: Float = .975f): Modifier = composed {
    val down by source.collectIsPressedAsState()
    val s by animateFloatAsState(if (down) pressed else 1f, spring(dampingRatio = .55f, stiffness = Spring.StiffnessMedium), label = "press")
    graphicsLayer { scaleX = s; scaleY = s }
}

/** Hands out arrival order to the cards of one page; cards that show up later arrive at once. */
class Stagger {
    private val start = android.os.SystemClock.uptimeMillis()
    private var n = 0
    fun next(): Int = if (android.os.SystemClock.uptimeMillis() - start > 500) 0 else n++
}

val LocalStagger = compositionLocalOf<Stagger?> { null }

/** [appear] in the order the page lays cards out; nothing outside a page. */
fun Modifier.staggered(): Modifier = composed {
    val s = LocalStagger.current ?: return@composed Modifier
    val i = remember { s.next() }
    Modifier.appear(i)
}

/** Fades and rises into place when first shown, [index] steps after the page opened. */
fun Modifier.appear(index: Int = 0): Modifier = composed {
    val a = remember { Animatable(0f) }
    LaunchedEffect(Unit) {
        kotlinx.coroutines.delay((index.coerceAtMost(8) * Motion.StaggerMs).toLong())
        a.animateTo(1f, tween(Motion.EnterMs, easing = FastOutSlowInEasing))
    }
    graphicsLayer { alpha = a.value; translationY = (1f - a.value) * 14.dp.toPx() }
}

/** A dot that breathes: live status (connected, sending). */
@Composable
fun LiveDot(color: Color, size: Dp = 8.dp) {
    val pulse = rememberInfiniteTransition(label = "live")
    val ring by pulse.animateFloat(0f, 1f, infiniteRepeatable(tween(1600, easing = LinearEasing), RepeatMode.Restart), label = "ring")
    Box(Modifier.size(size * 2.4f), contentAlignment = Alignment.Center) {
        Box(
            Modifier.size(size * (1f + ring * 1.4f)).graphicsLayer { alpha = (1f - ring) * .45f }.clip(CircleShape).background(color),
        )
        Box(Modifier.size(size).clip(CircleShape).background(color))
    }
}

/** Soft rings spreading out behind [content]: the phone is out there, waiting to be found. */
@Composable
fun Radar(color: Color, size: Dp, content: @Composable () -> Unit) {
    val wave = rememberInfiniteTransition(label = "radar")
    val p by wave.animateFloat(0f, 1f, infiniteRepeatable(tween(2600, easing = LinearEasing), RepeatMode.Restart), label = "wave")
    Box(Modifier.size(size * 1.9f), contentAlignment = Alignment.Center) {
        listOf(0f, .5f).forEach { offset ->
            val q = (p + offset) % 1f
            Box(
                Modifier.size(size * (1f + q * .9f)).graphicsLayer { alpha = (1f - q) * .22f }
                    .border(2.dp, color, CircleShape),
            )
        }
        content()
    }
}
