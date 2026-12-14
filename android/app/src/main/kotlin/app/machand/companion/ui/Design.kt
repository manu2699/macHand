package app.machand.companion.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.animateContentSize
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
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.machand.companion.R

// ---------------------------------------------------------------------------------------------
// Tokens: "Forest + Amber", cream by day, near black by night. docs/design/redesign/README.md is the spec,
// docs/design/android-tokens.md the readable version of what is implemented here.
// ---------------------------------------------------------------------------------------------

@Immutable
class Tokens(
    val dark: Boolean,
    /** Flat page colour under the ambient glows. */
    val ground: Color,
    val text: Color, val secondary: Color, val muted: Color,
    /** Primary button and selected pills: forest in light, cream in dark. [onPrimary] is the text on it. */
    val primary: Color, val onPrimary: Color,
    /** Amber-family text for quiet actions (Select all, Not now). */
    val accent: Color,
    val glassFill: Color, val glassEdge: Color, val glassRing: Color, val glassShadow: Color, val glassHighlight: Color,
    val heroFill: Color, val heroText: Color, val heroSub: Color, val heroDot: Color, val heroChip: Color,
    /** Neutral chip and secondary button fill (forest 7 % / cream 10 %). */
    val chip: Color,
    val okBg: Color, val okFg: Color,
    val warnBg: Color, val warnFg: Color,
    val errBg: Color, val errFg: Color,
    val switchOn: Color, val switchOff: Color,
    val track: Color, val divider: Color,
    /** Forest tile in light, cream tile in dark, and the icon on it. */
    val inkTile: Color, val inkTileIcon: Color,
    val tabFill: Color, val scanFill: Color,
    val sheetFill: Color,
)

private val ForestInk = Color(0xFF12332A)
private val CreamInk = Color(0xFFFFF4D6)
// Dark only: the near-black surface (and the ink on cream), and the pale tint of fills and borders.
private val NightInk = Color(0xFF121A16)
private val Haze = Color(0xFFE4F0E9)

private val Light = Tokens(
    dark = false,
    ground = Color(0xFFFFF6DD),
    text = ForestInk, secondary = Color(0xFF3C5A4F), muted = Color(0xFF587066),
    primary = ForestInk, onPrimary = CreamInk,
    accent = Color(0xFF8A5A00),
    glassFill = Color.White.copy(alpha = .58f), glassEdge = Color.White.copy(alpha = .60f), glassRing = ForestInk.copy(alpha = .07f),
    glassShadow = ForestInk.copy(alpha = .09f), glassHighlight = Color.White.copy(alpha = .90f),
    heroFill = ForestInk, heroText = CreamInk, heroSub = Color(0xFFB7CCC0), heroDot = CreamInk.copy(alpha = .10f), heroChip = CreamInk.copy(alpha = .14f),
    chip = ForestInk.copy(alpha = .07f),
    okBg = Color(0xFFD3F2DF), okFg = Color(0xFF0E5A33),
    warnBg = Color(0xFFFFE6A8), warnFg = Color(0xFF6F4300),
    errBg = Color(0xFFFFE1DC), errFg = Color(0xFF8A1F14),
    switchOn = Color(0xFF2FBF71), switchOff = ForestInk.copy(alpha = .20f),
    track = ForestInk.copy(alpha = .12f), divider = ForestInk.copy(alpha = .10f),
    inkTile = ForestInk, inkTileIcon = CreamInk,
    tabFill = Color(0xFFFFFCF3), scanFill = ForestInk,
    sheetFill = Color(0xFFFFFBEF),
)

private val Dark = Tokens(
    dark = true,
    ground = Color(0xFF0A0E0C),
    text = CreamInk, secondary = Color(0xFFC5CCC8), muted = Color(0xFF959D99),
    primary = CreamInk, onPrimary = NightInk,
    accent = Color(0xFFFEBC2E),
    glassFill = Haze.copy(alpha = .055f), glassEdge = Haze.copy(alpha = .10f), glassRing = Haze.copy(alpha = .09f),
    glassShadow = Color.Black.copy(alpha = .35f), glassHighlight = Haze.copy(alpha = .10f),
    heroFill = CreamInk, heroText = NightInk, heroSub = Color(0xFF46524C), heroDot = NightInk.copy(alpha = .10f), heroChip = NightInk.copy(alpha = .10f),
    chip = Haze.copy(alpha = .09f),
    okBg = Color(0xFF3DDC84).copy(alpha = .16f), okFg = Color(0xFF7BF0AE),
    warnBg = Color(0xFFFEBC2E).copy(alpha = .16f), warnFg = Color(0xFFFFD27A),
    errBg = Color(0xFFFF6F61).copy(alpha = .16f), errFg = Color(0xFFFFB4A9),
    switchOn = Color(0xFF3DDC84), switchOff = CreamInk.copy(alpha = .24f),
    track = Haze.copy(alpha = .14f), divider = Haze.copy(alpha = .10f),
    inkTile = CreamInk, inkTileIcon = NightInk,
    tabFill = Color(0xFF131816), scanFill = Color(0xFF0F3B2F),
    sheetFill = Color(0xFF121A16),
)

val LocalTokens = compositionLocalOf { Light }

object Design {
    val t: Tokens @Composable @ReadOnlyComposable get() = LocalTokens.current

    // Flat icon tiles, the same in both themes. The icon colour on each comes from [tileIcon].
    val Amber = Color(0xFFFEBC2E)
    val Mint = Color(0xFF3DDC84)
    val Coral = Color(0xFFFF6F61)
    val Forest = Color(0xFF12332A)
    val SoftMint = Color(0xFFBFE6CF)
    val SoftAmber = Color(0xFFF4DDA0)
    val Cream = Color(0xFFFFF4D6)

    val ButtonShape = RoundedCornerShape(16.dp)
    val ChipShape = RoundedCornerShape(99.dp)
    val CardShape = RoundedCornerShape(22.dp)
    val ListCardShape = RoundedCornerShape(22.dp)
    val HeroShape = RoundedCornerShape(30.dp)
    val SheetShape = RoundedCornerShape(26.dp)
    const val Tracking = -0.02f // em, titles

    /** The hard offset shadow of the hero card and the primary button, echoing the logo window's shadow. */
    val OffsetShadow = Color(0xFFFEBC2E)
}

/** Icon colour on a flat tile: near-black tints on mint and coral, cream on forest, forest elsewhere. */
fun tileIcon(tile: Color): Color = when (tile) {
    Design.Mint -> Color(0xFF06301B)
    Design.Coral -> Color(0xFF3A0B08)
    Design.Forest -> Design.Cream
    else -> Design.Forest
}

@Composable
fun MachandTheme(content: @Composable () -> Unit) {
    val t = if (isSystemInDarkTheme()) Dark else Light
    val scheme = if (t.dark) {
        darkColorScheme(
            primary = t.primary, onPrimary = t.onPrimary, background = t.ground, onBackground = t.text,
            surface = t.sheetFill, onSurface = t.text, onSurfaceVariant = t.secondary, outline = t.divider, outlineVariant = t.divider,
            surfaceContainerHigh = t.sheetFill,
        )
    } else {
        lightColorScheme(
            primary = t.primary, onPrimary = t.onPrimary, background = t.ground, onBackground = t.text,
            surface = t.sheetFill, onSurface = t.text, onSurfaceVariant = t.secondary, outline = t.divider, outlineVariant = t.divider,
            surfaceContainerHigh = t.sheetFill,
        )
    }
    CompositionLocalProvider(LocalTokens provides t) { MaterialTheme(colorScheme = scheme, content = content) }
}

// ---------------------------------------------------------------------------------------------
// Type: Bricolage Grotesque 700 for titles, Inter 400/500/600 for everything else (res/font, SIL OFL).
// ---------------------------------------------------------------------------------------------

val Bricolage = FontFamily(Font(R.font.bricolage_grotesque_bold, FontWeight.Bold))
val Inter = FontFamily(
    Font(R.font.inter_regular, FontWeight.Normal),
    Font(R.font.inter_medium, FontWeight.Medium),
    Font(R.font.inter_semibold, FontWeight.SemiBold),
)

private fun style(family: FontFamily, size: Float, weight: Int, line: Float? = null, tracking: Float = 0f) = TextStyle(
    fontFamily = family, fontSize = size.sp, fontWeight = FontWeight(weight),
    lineHeight = if (line != null) (size * line).sp else TextStyle.Default.lineHeight,
    letterSpacing = if (tracking != 0f) (size * tracking).sp else TextStyle.Default.letterSpacing,
)

object Type {
    /** Top-level screen title: Home greeting, Notifications, Clipboard, macDrop, Settings. */
    val ScreenTitle = style(Bricolage, 22f, 700, 1.15f, Design.Tracking)
    /** Title of a pushed page, beside its back button. */
    val Header = ScreenTitle
    /** Onboarding and pairing title. */
    val Hero = style(Bricolage, 28f, 700, 1.1f, Design.Tracking)
    /** The paired Mac's name on the hero card. */
    val HeroName = style(Bricolage, 18f, 700, 1.25f, -.01f)
    val DialogTitle = style(Bricolage, 18f, 700, 1.25f, -.01f)
    /** Card and feature tile title. */
    val CardTitle = style(Bricolage, 16f, 700, 1.3f)
    /** List row title and other strong Inter text. */
    val Title = style(Inter, 15f, 500, 1.3f)
    val Button = style(Inter, 14f, 600)
    val Subtitle = style(Inter, 13f, 500, 1.3f)
    val Note = style(Inter, 12.5f, 400, 1.35f)
    val Body = style(Inter, 14f, 400, 1.45f)
    val BodyMedium = style(Inter, 14.5f, 500, 1.3f)
    val Row = style(Inter, 15f, 500, 1.3f)
    val Section = style(Inter, 12.5f, 600, 1f, .08f)
    val Chip = style(Inter, 12f, 600)
    val Filter = style(Inter, 13f, 600)
    val Tab = style(Inter, 11.5f, 600)
}

@Composable
fun UiText(text: String, style: TextStyle, modifier: Modifier = Modifier, color: Color = Design.t.text, align: TextAlign? = null) =
    Text(text, modifier, color = color, style = style, textAlign = align)

// ---------------------------------------------------------------------------------------------
// Backdrop and glass
// ---------------------------------------------------------------------------------------------

/** One ambient glow: CSS `radial-gradient(rx% ry% at cx% cy%, color, transparent)`. */
private fun DrawScope.glow(cx: Float, cy: Float, rx: Float, ry: Float, color: Color) {
    val c = Offset(size.width * cx, size.height * cy)
    val radiusX = size.width * rx
    val radiusY = size.height * ry
    scale(scaleX = 1f, scaleY = radiusY / radiusX, pivot = c) {
        drawCircle(Brush.radialGradient(listOf(color, color.copy(alpha = 0f)), center = c, radius = radiusX), radius = radiusX, center = c)
    }
}

/** The page behind everything: the flat ground and three soft glows the glass picks up. */
@Composable
fun Backdrop(modifier: Modifier = Modifier.fillMaxSize(), content: @Composable () -> Unit) {
    val t = Design.t
    Box(
        modifier.drawBehind {
            drawRect(t.ground)
            // The boards list the glows top layer first; draw the bottom layer first.
            if (t.dark) {
                glow(0f, 1f, .50f, .24f, Color(0xFF2C4C40).copy(alpha = .14f))
                glow(1f, .40f, .40f, .22f, Design.Amber.copy(alpha = .07f))
                glow(.08f, .04f, .46f, .24f, Color(0xFF305C4A).copy(alpha = .20f))
            } else {
                glow(0f, 1f, .50f, .24f, Design.Amber.copy(alpha = .25f))
                glow(1f, .38f, .40f, .22f, Design.Mint.copy(alpha = .22f))
                glow(.08f, .04f, .46f, .24f, Design.Amber.copy(alpha = .45f))
            }
        },
    ) { content() }
}

/**
 * The glass surface: translucent fill, a hairline edge, a faint outer ring, a top highlight and a soft shadow.
 * Compose cannot blur what is behind it on minSdk 30, so there is no backdrop blur.
 */
fun Modifier.glass(t: Tokens, shape: Shape, shadow: Dp = 14.dp): Modifier =
    this
        .then(if (shadow > 0.dp) Modifier.shadow(shadow, shape, clip = false, ambientColor = t.glassShadow, spotColor = t.glassShadow) else Modifier)
        .border(1.dp, t.glassRing, shape)
        .padding(1.dp)
        .clip(shape)
        .background(t.glassFill)
        .drawBehind { drawRect(t.glassHighlight, topLeft = Offset(0f, 1.dp.toPx()), size = size.copy(height = 1.dp.toPx())) }
        .border(1.dp, t.glassEdge, shape)

/** Frosted card. */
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
        .glass(t, shape)
    val m = if (onClick != null) base.clickable(interactionSource = source, indication = androidx.compose.foundation.LocalIndication.current, onClick = onClick) else base
    Column(m.animateContentSize(spring(stiffness = Spring.StiffnessMediumLow)).padding(padding), content = content)
}

/** A faint dot grid, the hero's texture: 1 dp dots every 14 dp. */
private fun DrawScope.dots(color: Color) {
    val step = 14.dp.toPx()
    val r = 1.dp.toPx()
    var y = step / 2
    while (y < size.height) {
        var x = step / 2
        while (x < size.width) { drawCircle(color, r, Offset(x, y)); x += step }
        y += step
    }
}

/**
 * The one hero per screen: solid forest (light) or cream (dark) with a dot texture and the signature hard amber
 * shadow, drawn as a second rounded shape [shadowOffset] right and down, not as elevation.
 */
@Composable
fun HeroCard(
    modifier: Modifier = Modifier, radius: Dp = 30.dp, padding: Dp = 20.dp, shadowOffset: Dp = 5.dp,
    onClick: (() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit,
) {
    val t = Design.t
    val shape = RoundedCornerShape(radius)
    val source = remember { MutableInteractionSource() }
    Box(
        modifier.staggered().fillMaxWidth()
            .then(if (onClick != null) Modifier.pressScale(source) else Modifier)
            .padding(end = shadowOffset, bottom = shadowOffset),
    ) {
        Box(Modifier.matchParentSize().offset(x = shadowOffset, y = shadowOffset).clip(shape).background(Design.OffsetShadow))
        Column(
            Modifier.fillMaxWidth().clip(shape).background(t.heroFill).drawBehind { dots(t.heroDot) }
                .then(if (onClick != null) Modifier.clickable(interactionSource = source, indication = androidx.compose.foundation.LocalIndication.current, onClick = onClick) else Modifier)
                .padding(padding),
            content = content,
        )
    }
}

/** A small pill on the hero card ("Files ready"). */
@Composable
fun HeroChip(text: String, icon: ImageVector? = null) {
    val t = Design.t
    Row(
        Modifier.clip(Design.ChipShape).background(t.heroChip).padding(horizontal = 11.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) Glyph(icon, t.heroText, 14.dp)
        Text(text, style = Type.Chip, color = t.heroText, maxLines = 1)
    }
}

/** The button on a hero card: the hero's text colour as fill, so it inverts with the card. */
@Composable
fun HeroButton(text: String, modifier: Modifier = Modifier, icon: ImageVector? = null, enabled: Boolean = true, onClick: () -> Unit) {
    val t = Design.t
    val source = remember { MutableInteractionSource() }
    val shape = RoundedCornerShape(15.dp)
    Row(
        modifier.pressScale(source, .96f).height(40.dp).alpha(if (enabled) 1f else .5f).clip(shape).background(t.heroText)
            .clickable(interactionSource = source, indication = androidx.compose.foundation.LocalIndication.current, enabled = enabled, onClick = onClick)
            .padding(horizontal = 18.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) Glyph(icon, t.heroFill, 18.dp)
        Text(text, style = Type.Button, color = t.heroFill, maxLines = 1)
    }
}

/**
 * The overflow button of a hero card: a round "more" chip in the hero's own colours that opens a short menu
 * (Disconnect, Turn off). Rare actions live here instead of a full-width button under the page.
 */
@Composable
fun HeroMenu(items: List<Pair<String, () -> Unit>>, modifier: Modifier = Modifier) {
    val t = Design.t
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        Box(
            Modifier.size(36.dp).clip(CircleShape).background(t.heroChip).clickable { open = true }
                .semantics { contentDescription = "More" },
            contentAlignment = Alignment.Center,
        ) { Glyph(Icons.More, t.heroText, 20.dp) }
        androidx.compose.material3.DropdownMenu(
            expanded = open, onDismissRequest = { open = false },
            modifier = Modifier.background(t.sheetFill),
        ) {
            items.forEach { (label, action) ->
                androidx.compose.material3.DropdownMenuItem(
                    text = { Text(label, style = Type.Title, color = t.text) },
                    onClick = { open = false; action() },
                )
            }
        }
    }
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
    val Coffee = icon("coffee", 1.8f, "M4 9h13v5a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5z", "M17 11h1.5a2.5 2.5 0 0 1 0 5H17", "M8 3.5c-.6.8.6 1.7 0 2.5", "M12 3.5c-.6.8.6 1.7 0 2.5")
    val Laptop = icon("laptop", 1.9f, "M6 5h12a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2z", "M2 20h20")
    /** Cog with a hub: reads as Settings (the sliders it replaced read as filters). */
    val Gear = icon(
        "gear", 1.8f,
        "M15 12a3 3 0 1 1-6 0a3 3 0 1 1 6 0z",
        "M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-2 2 2 2 0 0 1-2-2v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1-2-2 2 2 0 0 1 2-2h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 2-2 2 2 0 0 1 2 2v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 2 2 2 2 0 0 1-2 2h-.09a1.65 1.65 0 0 0-1.51 1z",
    )
    val Transfer = icon("transfer", 1.9f, "m17 3 4 4-4 4", "M3 7h18", "m7 21-4-4 4-4", "M21 17H3")
    val Folder = icon("folder", 1.9f, "M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z")
    val Check = icon("check", 2.2f, "M5 12.5l4.5 4.5L19 7.5")
    val Warning = icon("warning", 1.8f, "m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3", "M12 9v4", "M12 17h.01")
    val Bell = icon("bell", 1.9f, "M6 8a6 6 0 1 1 12 0c0 7 3 9 3 9H3s3-2 3-9", "M10.3 21a1.9 1.9 0 0 0 3.4 0")
    val ChevronRight = icon("chevron-right", 2f, "M9 6l6 6-6 6")
    val ChevronLeft = icon("chevron-left", 2f, "M15 6l-6 6 6 6")
    val Close = icon("close", 2f, "M6 6l12 12M18 6L6 18")
    val More = icon("more", 2.6f, "M5 12h.01", "M12 12h.01", "M19 12h.01")
    val Home = icon("home", 1.9f, "M3 11l9-8 9 8", "M5 10v10h14V10", "M10 20v-6h4v6")
    val Grid = icon("grid", 1.8f, "M3 3h7v7H3z", "M14 3h7v7h-7z", "M14 14h7v7h-7z", "M3 14h7v7H3z")
    val Search = icon("search", 1.9f, "M18 11a7 7 0 1 1-14 0a7 7 0 1 1 14 0z", "M21 21l-4.3-4.3")
    val Info = icon("info", 1.8f, "M22 12a10 10 0 1 1-20 0a10 10 0 1 1 20 0z", "M12 16v-4", "M12 8h.01")
    val Clipboard = icon("clipboard", 1.9f, "M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2", "M9 2h6a1 1 0 0 1 1 1v2a1 1 0 0 1-1 1H9a1 1 0 0 1-1-1V3a1 1 0 0 1 1-1z")
    val Send = icon("send", 1.9f, "M22 2L11 13", "M22 2l-7 20-4-9-9-4z")
    val ArrowUp = icon("arrow-up", 1.9f, "M12 19V5", "m5 12 7-7 7 7")
    val ArrowDown = icon("arrow-down", 1.9f, "M12 5v14", "m19 12-7 7-7-7")
    val Upload = icon("upload", 2f, "M12 16V5", "M7 9l5-5 5 5", "M5 20h14")
    val Link = icon("link", 1.9f, "M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1", "M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1")
    val Image = icon("image", 1.9f, "M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z", "M10 9a1.5 1.5 0 1 1-3 0a1.5 1.5 0 1 1 3 0z", "M21 15l-5-5L5 21")
    val Video = icon("video", 1.9f, "M4 6h10a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2z", "M22 8l-6 4 6 4z")
    val File = icon("file", 1.9f, "M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z", "M14 2v6h6")
    val Lock = icon("lock", 2f, "M6.5 10h11a2.5 2.5 0 0 1 2.5 2.5v6a2.5 2.5 0 0 1-2.5 2.5h-11A2.5 2.5 0 0 1 4 18.5v-6A2.5 2.5 0 0 1 6.5 10z", "M8 10V7a4 4 0 0 1 8 0v3")
    val Copy = icon("copy", 1.9f, "M11.5 9h7a2.5 2.5 0 0 1 2.5 2.5v7a2.5 2.5 0 0 1-2.5 2.5h-7A2.5 2.5 0 0 1 9 18.5v-7A2.5 2.5 0 0 1 11.5 9z", "M5 15H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1h10a1 1 0 0 1 1 1v1")
    val Message = icon("message", 1.9f, "M21 12a8 8 0 0 1-11.6 7.1L4 20l1-4.6A8 8 0 1 1 21 12z")
    val Plus = icon("plus", 2f, "M12 5v14M5 12h14")
    val Qr = icon(
        "qr", 2f, "M4 3h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z",
        "M15 3h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1h-5a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z",
        "M4 14h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H4a1 1 0 0 1-1-1v-5a1 1 0 0 1 1-1z",
        "M14 14h3v3M21 14v.01M14 21h.01M17.5 21H21v-3.5",
    )
    val Wifi = icon("wifi", 1.9f, "M2 9a16 16 0 0 1 20 0", "M5.5 12.5a11 11 0 0 1 13 0", "M9 16a6 6 0 0 1 6 0", "M12 20h.01")
    val Bolt = icon("bolt", 1.9f, "M13 2L4 14h7l-1 8 9-12h-7z")
    val Shield = icon("shield", 1.9f, "M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z")
    val Phone = icon(
        "phone", 1.8f,
        "M22 16.92v3a2 2 0 0 1-2.18 2 19.79 19.79 0 0 1-8.63-3.07 19.5 19.5 0 0 1-6-6 19.79 19.79 0 0 1-3.07-8.67A2 2 0 0 1 4.11 2h3a2 2 0 0 1 2 1.72 12.84 12.84 0 0 0 .7 2.81 2 2 0 0 1-.45 2.11L8.09 9.91a16 16 0 0 0 6 6l1.27-1.27a2 2 0 0 1 2.11-.45 12.84 12.84 0 0 0 2.81.7A2 2 0 0 1 22 16.92z",
    )
    val MapPin = icon("map-pin", 1.9f, "M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0z", "M15 10a3 3 0 1 1-6 0a3 3 0 1 1 6 0z")
}

@Composable
fun Glyph(icon: ImageVector, tint: Color, size: Dp = 24.dp, modifier: Modifier = Modifier) {
    val painter: Painter = rememberVectorPainter(icon)
    Image(painter, null, modifier.size(size), colorFilter = ColorFilter.tint(tint))
}

// ---------------------------------------------------------------------------------------------
// Components
// ---------------------------------------------------------------------------------------------

/**
 * Flat icon tile. [color] null is the ink tile: forest with a cream icon in light, cream with a forest icon in dark.
 * Radius defaults to 27 % of the size.
 */
@Composable
fun Tile(icon: ImageVector, size: Dp = 44.dp, radius: Dp = size * .27f, glyph: Dp = size * .5f, color: Color? = null) {
    val t = Design.t
    val bg = color ?: t.inkTile
    val fg = if (color == null) t.inkTileIcon else tileIcon(color)
    Box(Modifier.size(size).clip(RoundedCornerShape(radius)).background(bg), contentAlignment = Alignment.Center) { Glyph(icon, fg, glyph) }
}

enum class ChipKind { Ok, Warn, Idle, Error }

@Composable
fun Chip(text: String, kind: ChipKind = ChipKind.Ok, icon: ImageVector? = null) {
    val t = Design.t
    val (bg, fg) = when (kind) {
        ChipKind.Ok -> t.okBg to t.okFg
        ChipKind.Warn -> t.warnBg to t.warnFg
        ChipKind.Idle -> t.chip to t.secondary
        ChipKind.Error -> t.errBg to t.errFg
    }
    Row(
        Modifier.clip(Design.ChipShape).background(bg).padding(horizontal = 10.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) Glyph(icon, fg, 12.dp)
        Text(text, style = Type.Chip, color = fg, maxLines = 1)
    }
}

/**
 * Primary action: solid forest (cream in dark) with the 3 dp hard amber shadow. Wraps its label unless [modifier]
 * gives it a width (the default fills the row).
 */
@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier.fillMaxWidth(), icon: ImageVector? = null, enabled: Boolean = true, onClick: () -> Unit) {
    val t = Design.t
    val source = remember { MutableInteractionSource() }
    val down by source.collectIsPressedAsState()
    // Pressed, the button sinks onto its shadow.
    val sink by animateDpAsState(if (down && enabled) 2.dp else 0.dp, spring(dampingRatio = .6f, stiffness = Spring.StiffnessMedium), label = "sink")
    Box(modifier.alpha(if (enabled) 1f else .5f).padding(end = 3.dp, bottom = 3.dp), propagateMinConstraints = true) {
        Box(Modifier.matchParentSize().offset(x = 3.dp, y = 3.dp).clip(Design.ButtonShape).background(Design.OffsetShadow))
        Row(
            Modifier.offset(x = sink, y = sink).heightIn(min = 46.dp).clip(Design.ButtonShape).background(t.primary)
                .clickable(interactionSource = source, indication = androidx.compose.foundation.LocalIndication.current, enabled = enabled, onClick = onClick)
                .padding(horizontal = 20.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically,
        ) {
            if (icon != null) Glyph(icon, t.onPrimary, 18.dp)
            Text(text, style = Type.Button, color = t.onPrimary, maxLines = 1)
        }
    }
}

/** Secondary action: the neutral chip fill and a hairline edge, ink text. */
@Composable
fun SecondaryButton(text: String, modifier: Modifier = Modifier.fillMaxWidth(), icon: ImageVector? = null, enabled: Boolean = true, onClick: () -> Unit) {
    val t = Design.t
    val source = remember { MutableInteractionSource() }
    Row(
        modifier.pressScale(source, .96f).alpha(if (enabled) 1f else .5f).heightIn(min = 46.dp).clip(Design.ButtonShape).background(t.chip)
            .border(1.dp, t.glassEdge, Design.ButtonShape)
            .clickable(interactionSource = source, indication = androidx.compose.foundation.LocalIndication.current, enabled = enabled, onClick = onClick)
            .padding(horizontal = 18.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) Glyph(icon, t.text, 18.dp)
        Text(text, style = Type.Button, color = t.text, maxLines = 1)
    }
}

/** A quieter secondary action ("Disconnect", "Turn off"): same look as [SecondaryButton]. */
@Composable
fun OutlinedButton(text: String, modifier: Modifier = Modifier.fillMaxWidth(), onClick: () -> Unit) =
    SecondaryButton(text, modifier, onClick = onClick)

/** Secondary action with an optional icon, in place inside cards. */
@Composable
fun TonalButton(text: String, modifier: Modifier = Modifier.fillMaxWidth(), icon: ImageVector? = null, onClick: () -> Unit) =
    SecondaryButton(text, modifier, icon, onClick = onClick)

/** A quiet text action: accent colour, no container. */
@Composable
fun TextAction(text: String, modifier: Modifier = Modifier, color: Color = Design.t.accent, vertical: Dp = 10.dp, onClick: () -> Unit) =
    Text(
        text, style = Type.Filter, color = color,
        modifier = modifier.clip(Design.ButtonShape).clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = vertical),
    )

private fun Modifier.label(desc: String): Modifier = semantics { contentDescription = desc }

/** A 40 dp glass circle holding one icon: the header's settings, search, back and close buttons. */
@Composable
fun CircleButton(icon: ImageVector, description: String, onClick: () -> Unit) {
    val t = Design.t
    val source = remember { MutableInteractionSource() }
    Box(
        Modifier.size(40.dp).pressScale(source, .9f).clip(CircleShape).background(t.glassFill).border(1.dp, t.glassEdge, CircleShape)
            .clickable(interactionSource = source, indication = androidx.compose.foundation.LocalIndication.current, onClick = onClick)
            .label(description),
        contentAlignment = Alignment.Center,
    ) { Glyph(icon, t.text, 20.dp) }
}

/** On/off switch. [compact] is the small one on feature tiles and list rows. */
@Composable
fun Switch(checked: Boolean, onChange: ((Boolean) -> Unit)?, enabled: Boolean = true, compact: Boolean = false) {
    val t = Design.t
    val w = if (compact) 40.dp else 46.dp
    val h = if (compact) 24.dp else 28.dp
    val thumb = if (compact) 18.dp else 22.dp
    val inset = (h - thumb) / 2
    val track by animateColorAsState(if (checked) t.switchOn else t.switchOff, tween(220), label = "switch-track")
    val x by animateDpAsState(if (checked) w - thumb - inset else inset, spring(dampingRatio = .62f, stiffness = Spring.StiffnessMediumLow), label = "switch-thumb")
    Box(
        Modifier.alpha(if (enabled) 1f else .5f).size(w, h).clip(CircleShape).background(track)
            .then(if (onChange != null && enabled) Modifier.clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { onChange(!checked) } else Modifier),
    ) {
        Box(
            Modifier.padding(start = x, top = inset).size(thumb)
                .shadow(2.dp, CircleShape, ambientColor = Color.Black.copy(alpha = .3f), spotColor = Color.Black.copy(alpha = .3f))
                .clip(CircleShape).background(Color(0xFFFEFEFE)),
        )
    }
}

@Composable
fun ProgressBar(fraction: Float, color: Color = Design.t.switchOn, modifier: Modifier = Modifier) {
    val t = Design.t
    val f by animateFloatAsState(fraction.coerceIn(0f, 1f), tween(600, easing = FastOutSlowInEasing), label = "progress")
    Box(modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(3.dp)).background(t.track)) {
        Box(Modifier.fillMaxSize().drawBehind { drawRoundRect(color, size = size.copy(width = size.width * f), cornerRadius = CornerRadius(3.dp.toPx())) })
    }
}

enum class Tone { Neutral, Ok, Warn }

/** A plain-words note ("Android needs a tap…"): neutral chip fill, or the ok and warn chip colours. */
@Composable
fun InfoBanner(text: String, icon: ImageVector? = null, modifier: Modifier = Modifier, tone: Tone = Tone.Neutral) {
    val t = Design.t
    val (bg, fg) = when (tone) { Tone.Neutral -> t.chip to t.secondary; Tone.Ok -> t.okBg to t.okFg; Tone.Warn -> t.warnBg to t.warnFg }
    Row(
        modifier.staggered().fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(bg).padding(horizontal = 14.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Top,
    ) {
        if (icon != null) Glyph(icon, if (tone == Tone.Neutral) t.text else fg, 18.dp)
        Text(text, style = Type.Note.copy(fontWeight = FontWeight.Medium, lineHeight = (12.5f * 1.4f).sp), color = fg)
    }
}

/** Coral-tinted card for something that stopped working. */
@Composable
fun ErrorCard(title: String, text: String, content: @Composable ColumnScope.() -> Unit = {}) {
    val t = Design.t
    Column(Modifier.staggered().fillMaxWidth().clip(Design.CardShape).background(t.errBg).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            Glyph(Icons.Warning, t.errFg, 22.dp)
            Column {
                Text(title, style = Type.CardTitle, color = t.errFg)
                Text(text, style = Type.Note.copy(lineHeight = (12.5f * 1.4f).sp), color = t.errFg, modifier = Modifier.padding(top = 2.dp))
            }
        }
        content()
    }
}

/** Status strip ("Notification sync is off"): ok or neutral chip colours. */
@Composable
fun StatusBanner(text: String, ok: Boolean = true) {
    val t = Design.t
    val bg = if (ok) t.okBg else t.chip
    val fg = if (ok) t.okFg else t.secondary
    Row(
        Modifier.staggered().fillMaxWidth().animateContentSize().clip(RoundedCornerShape(18.dp)).background(bg).padding(horizontal = 14.dp, vertical = 11.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (ok) Glyph(Icons.Check, fg, 16.dp)
        Text(text, style = Type.Note.copy(fontWeight = FontWeight.Medium), color = fg)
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
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Tile(icon, 44.dp, 12.dp, 22.dp, color = tileColor)
        Column(Modifier.weight(1f)) {
            Text(title, style = Type.CardTitle, color = Design.t.text)
            Text(subtitle, style = Type.Note, color = subtitleColor, modifier = Modifier.padding(top = 3.dp))
        }
        trailing()
    }
}

/**
 * One row of a list card: a small tile (or a letter tile when [letter] is set), title, secondary line, trailing
 * slot. Rows are split by [ListDivider].
 */
@Composable
fun ListRow(
    icon: ImageVector?, title: String, subtitle: String?, tileColor: Color? = null, subtitleColor: Color = Design.t.muted,
    titleStyle: TextStyle = Type.Title, letter: String? = null, onClick: (() -> Unit)? = null,
    /** Replaces the tile (an app's own icon, say). */
    leading: (@Composable () -> Unit)? = null,
    trailing: @Composable RowScope.() -> Unit = {},
) {
    Row(
        Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (leading != null) leading()
        else if (letter != null) LetterTile(letter, tileColor)
        else if (icon != null) Tile(icon, 38.dp, 10.dp, 19.dp, color = tileColor)
        Column(Modifier.weight(1f)) {
            Text(title, style = titleStyle, color = Design.t.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (subtitle != null) Text(subtitle, style = Type.Note, color = subtitleColor, modifier = Modifier.padding(top = 2.dp), maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        trailing()
    }
}

/** A 40 dp tile with one letter: the stand-in for an icon that is not there. */
@Composable
fun LetterTile(letter: String, tileColor: Color?) {
    val bg = tileColor ?: Design.t.inkTile
    Box(Modifier.size(40.dp).clip(RoundedCornerShape(11.dp)).background(bg), contentAlignment = Alignment.Center) {
        Text(letter, style = Type.CardTitle.copy(fontSize = 17.sp, lineHeight = 17.sp), color = if (tileColor == null) Design.t.inkTileIcon else tileIcon(tileColor))
    }
}

@Composable
fun ListDivider() = Box(Modifier.fillMaxWidth().height(1.dp).background(Design.t.divider))

/** A 36 dp square icon button inside a list row (copy, send). */
@Composable
fun SquareIconButton(icon: ImageVector, description: String, onClick: () -> Unit) {
    val t = Design.t
    Box(
        Modifier.size(36.dp).clip(RoundedCornerShape(12.dp)).background(t.chip).clickable(onClick = onClick).label(description),
        contentAlignment = Alignment.Center,
    ) { Glyph(icon, t.text, 17.dp) }
}

/** Feature tile on Home: icon tile and a switch or chevron on top, title and one live status line below. */
@Composable
fun FeatureTile(
    icon: ImageVector, tileColor: Color, title: String, status: String, modifier: Modifier = Modifier,
    statusColor: Color = Design.t.secondary, onClick: () -> Unit, trailing: (@Composable () -> Unit)? = null,
) {
    Glass(modifier.height(116.dp), padding = 14.dp, onClick = onClick) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Tile(icon, 40.dp, 11.dp, 20.dp, color = tileColor)
            Spacer(Modifier.weight(1f))
            if (trailing != null) trailing() else Glyph(Icons.ChevronRight, Design.t.muted, 18.dp)
        }
        Spacer(Modifier.weight(1f))
        Text(title, style = Type.CardTitle, color = Design.t.text, maxLines = 1)
        Text(status, style = Type.Note, color = statusColor, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 3.dp))
    }
}

@Composable
fun Checklist(items: List<String>) {
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        items.forEach {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
                Box(Modifier.size(22.dp).clip(CircleShape).background(Design.t.okBg), contentAlignment = Alignment.Center) {
                    Glyph(Icons.Check, Design.t.okFg, 14.dp)
                }
                Text(it, style = Type.BodyMedium.copy(lineHeight = (14.5f * 1.4f).sp), color = Design.t.text)
            }
        }
    }
}

/** The step number on Pair and in numbered guides: a 28 dp chip circle. */
@Composable
fun StepBadge(n: Int) {
    Box(Modifier.size(28.dp).clip(CircleShape).background(Design.t.chip), contentAlignment = Alignment.Center) {
        Text("$n", style = Type.CardTitle.copy(fontSize = 13.sp, lineHeight = 13.sp), color = Design.t.text)
    }
}

/** A numbered step line: badge and one line of text. */
@Composable
fun StepLine(n: Int, text: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 7.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        StepBadge(n)
        Text(text, style = Type.BodyMedium, color = Design.t.text)
    }
}

/** "Step 2 of 4"-style neutral pill. */
@Composable
fun PillLabel(text: String) {
    val t = Design.t
    Text(text, style = Type.Chip, color = t.text, maxLines = 1, modifier = Modifier.clip(Design.ChipShape).background(t.chip).padding(horizontal = 10.dp, vertical = 6.dp))
}

@Composable
fun SectionLabel(text: String, trailing: @Composable RowScope.() -> Unit = {}) =
    Row(Modifier.staggered().fillMaxWidth().padding(start = 4.dp, end = 4.dp, top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(text.uppercase(), style = Type.Section, color = Design.t.muted, modifier = Modifier.weight(1f))
        trailing()
    }

/**
 * Screen header. Top-level tabs: big title, optional subtitle, buttons at the right. Pushed pages: a back
 * button before the title, or a close button at the right ([close]).
 */
@Composable
fun PageHeader(
    title: String, back: (() -> Unit)? = null, subtitle: String? = null, close: (() -> Unit)? = null,
    trailing: @Composable RowScope.() -> Unit = {},
) {
    Row(
        Modifier.fillMaxWidth().padding(top = 6.dp, bottom = 2.dp, start = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = if (subtitle != null) Alignment.Top else Alignment.CenterVertically,
    ) {
        if (back != null) CircleButton(Icons.ChevronLeft, "Back", back)
        Column(Modifier.weight(1f).padding(top = if (back != null && subtitle != null) 6.dp else 0.dp)) {
            Text(title, style = if (back != null) Type.Header else Type.ScreenTitle, color = Design.t.text)
            if (subtitle != null) Text(subtitle, style = Type.Subtitle, color = Design.t.muted, modifier = Modifier.padding(top = 2.dp))
        }
        trailing()
        if (close != null) CircleButton(Icons.Close, "Close", close)
    }
}

/** A pill filter: solid primary when chosen, glass otherwise. */
@Composable
fun FilterChip(text: String, selected: Boolean, onClick: () -> Unit) {
    val t = Design.t
    val m = if (selected) Modifier.background(t.primary) else Modifier.background(t.glassFill).border(1.dp, t.glassEdge, Design.ChipShape)
    Text(
        text, style = Type.Filter, color = if (selected) t.onPrimary else t.secondary, maxLines = 1,
        modifier = Modifier.clip(Design.ChipShape).then(m).clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 8.dp),
    )
}

@Composable
fun SearchPill(value: String, onChange: (String) -> Unit, placeholder: String = "Search apps") {
    val t = Design.t
    Row(
        Modifier.fillMaxWidth().height(44.dp).clip(CircleShape).background(t.glassFill).border(1.dp, t.glassEdge, CircleShape).padding(horizontal = 18.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        Glyph(Icons.Search, t.muted, 20.dp)
        Box(Modifier.weight(1f)) {
            if (value.isEmpty()) Text(placeholder, style = Type.Body, color = t.muted)
            androidx.compose.foundation.text.BasicTextField(
                value, onChange, singleLine = true, textStyle = Type.Body.copy(color = t.text),
                cursorBrush = SolidColor(t.text), modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

/** A dialog sheet: near-opaque cream (near black in dark), hairline ring, 26 dp corners. */
@Composable
fun DialogSheet(onDismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val t = Design.t
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        CompositionLocalProvider(LocalTokens provides t) {
            Column(
                Modifier.padding(horizontal = 24.dp).fillMaxWidth()
                    .shadow(24.dp, Design.SheetShape, ambientColor = t.glassShadow, spotColor = t.glassShadow)
                    .clip(Design.SheetShape).background(t.sheetFill).border(1.dp, t.glassRing, Design.SheetShape)
                    .padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally,
                content = content,
            )
        }
    }
}

enum class Tab(val label: String, val icon: ImageVector) {
    Home("Home", Icons.Home), Alerts("Alerts", Icons.Bell), Clipboard("Clipboard", Icons.Clipboard), MacDrop("macDrop", Icons.Send),
}

/** Height of the floating [TabBar] plus the gap below it: content scrolls this far clear of it (the nav bar is added). */
val TabBarClearance = 68.dp + 20.dp

/**
 * A floating, fully round glass pill 18 dp from the sides and 20 dp from the bottom. The selected tab sits in a
 * solid pill (forest with a cream icon in light, cream with a forest icon in dark) that springs from tab to tab.
 */
@Composable
fun TabBar(selected: Tab, onSelect: (Tab) -> Unit) {
    val t = Design.t
    val outer = RoundedCornerShape(34.dp)
    val inner = RoundedCornerShape(26.dp)
    val index = Tab.entries.indexOf(selected)
    val gap = 4.dp
    Box(
        Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.navigationBars).padding(start = 18.dp, end = 18.dp, bottom = 20.dp)
            .shadow(16.dp, outer, clip = false, ambientColor = t.glassShadow, spotColor = t.glassShadow)
            .border(1.dp, t.glassRing, outer).padding(1.dp)
            .clip(outer)
            // The boards' 72 % fill relies on backdrop blur, which Compose cannot do here on minSdk 30; a fully opaque
            // fill keeps the labels readable over scrolling content (anything less lets list rows ghost through).
            .background(t.tabFill)
            .border(1.dp, t.glassEdge, outer)
            .height(66.dp).padding(horizontal = 8.dp, vertical = 7.dp),
    ) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val n = Tab.entries.size
            val slot = (maxWidth - gap * (n - 1)) / n
            val x by animateDpAsState((slot + gap) * index, spring(dampingRatio = .72f, stiffness = Spring.StiffnessMediumLow), label = "tab-pill")
            Box(Modifier.offset(x = x).width(slot).fillMaxHeight().clip(inner).background(t.primary))
            Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(gap)) {
                Tab.entries.forEach { tab ->
                    val on = tab == selected
                    val c by animateColorAsState(if (on) t.onPrimary else t.muted, tween(220), label = "tab")
                    val lift by animateFloatAsState(if (on) 1.06f else 1f, spring(dampingRatio = .45f, stiffness = Spring.StiffnessMedium), label = "tab-lift")
                    Column(
                        Modifier.weight(1f).fillMaxHeight().clip(inner)
                            .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null) { onSelect(tab) },
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(3.dp, Alignment.CenterVertically),
                    ) {
                        Glyph(tab.icon, c, 21.dp, Modifier.graphicsLayer { scaleX = lift; scaleY = lift })
                        Text(tab.label, style = Type.Tab, color = c, maxLines = 1)
                    }
                }
            }
        }
    }
}

/** The settings button at the top right of each top-level tab: a glass circle with the gear icon. */
@Composable
fun SettingsGear(onClick: () -> Unit) = CircleButton(Icons.Gear, "Settings", onClick)

/** The developer's tip page. Tips go toward the Apple developer fee that lets the Mac app be signed. */
const val COFFEE_URL = "https://buymeacoffee.com/manu2699"

/** A small amber cup at the top right of each settings page; opens the tip page in the browser. */
@Composable
fun CoffeeButton() {
    val t = Design.t
    val uri = androidx.compose.ui.platform.LocalUriHandler.current
    Box(
        Modifier.size(34.dp).clip(CircleShape).background(t.glassFill).border(1.dp, t.glassEdge, CircleShape)
            .clickable { runCatching { uri.openUri(COFFEE_URL) } }
            .label("Buy me a coffee"),
        contentAlignment = Alignment.Center,
    ) { Glyph(Icons.Coffee, t.accent, 17.dp) }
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
                Modifier.size(size * (1f + q * .9f)).graphicsLayer { alpha = (1f - q) * .26f }
                    .border(1.5.dp, color, CircleShape),
            )
        }
        content()
    }
}
