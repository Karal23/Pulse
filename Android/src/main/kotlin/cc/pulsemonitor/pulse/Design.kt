package cc.pulsemonitor.pulse

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.interaction.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.style.*
import androidx.compose.ui.unit.*
import kotlin.math.*

@Immutable
internal class Ink(
    val dark: Boolean,
    val accent: Color = if (dark) Color(0xFF4DB0FF) else Color(0xFF055EE3),
    val skin: ThemeSkin? = null,
) {
    val page = skin?.color("page", dark) ?: if (dark) Color.Black else Color(0xFFF2F2F7)
    val card = skin?.color("card", dark) ?: if (dark) Color(0xFF1C1C1E) else Color.White
    val text = skin?.color("ink", dark) ?: if (dark) Color(0xFFFAFAFC) else Color(0xFF06070A)
    val muted = skin?.color("secondary", dark) ?: if (dark) Color(0xFF9F9FA7) else Color(0xFF77777D)
    private val markers =
        skin?.let { List(it.accents) { index -> it.color(index.toString(), dark) } }
            ?: listOf(accent)

    fun marker(i: Int): Color = markers[i % markers.size]

    val hint = if (dark) Color(0xFF6B6B72) else Color(0xFFB9BAC0)
    val stroke = text.copy(alpha = if (dark) .13f else .11f)
    val ocean = if (dark) Color(0xFF24DBC2) else Color(0xFF007B6B)
    val amber = if (dark) Color(0xFFFFAC45) else Color(0xFFB85000)
    val danger = if (dark) Color(0xFFFF6A65) else Color(0xFFCB201F)
    val purple = if (dark) Color(0xFFDF56F6) else Color(0xFFBC2FDB)
    val indigo = if (dark) Color(0xFF7979FF) else Color(0xFF5856D6)
    val glass = if (dark) Color(0xFF28292C) else Color.White
    val seriesBlue = if (dark) Color(0xFF4DB0FF) else Color(0xFF055EE3)
    val lines = listOf(seriesBlue, purple, ocean, amber, indigo, danger)
}

internal val LocalPalette = staticCompositionLocalOf { Ink(false) }
internal val ink: Ink
    @Composable get() = LocalPalette.current
internal val medium = FontWeight.Medium
internal val semi = FontWeight.SemiBold
internal val bold = FontWeight.Bold
internal val capsule = RoundedCornerShape(50)

@Composable
internal fun PulseAppearance(dark: Boolean, layout: ThemeLayout, body: @Composable () -> Unit) {
    val palette = remember(dark, layout) { Ink(dark, layout.tint(dark), layout.style.skin) }
    CompositionLocalProvider(
        LocalPalette provides palette,
        LocalLayout provides layout,
        LocalLettering provides titleFont(layout.style.skin),
    ) {
        MaterialTheme(
            colorScheme =
                if (dark) darkColorScheme(primary = palette.accent, surface = palette.card)
                else lightColorScheme(primary = palette.accent, surface = palette.card),
            content = body,
        )
    }
}

@Composable
internal fun Label(
    text: String,
    size: Int = 16,
    color: Color = ink.text,
    weight: FontWeight = FontWeight.Normal,
    modifier: Modifier = Modifier,
    maxLines: Int = 1,
    align: TextAlign = TextAlign.Start,
    lettering: Int? = null,
) {
    val hand = if (lettering != null) LocalLettering.current else null
    val pt = if (hand != null && lettering != null) lettering else size
    Text(
        text,
        color = color,
        fontSize = pt.sp,
        fontFamily = hand,
        fontWeight = weight,
        modifier = modifier,
        maxLines = maxLines,
        overflow = TextOverflow.Ellipsis,
        textAlign = align,
        style =
            TextStyle(
                fontFeatureSettings = "tnum",
                lineHeight = (pt * if (hand != null) 1.16f else 1.26f).sp,
                platformStyle = PlatformTextStyle(includeFontPadding = false),
            ),
    )
}

@Composable
internal fun Modifier.press(enabled: Boolean = true, action: () -> Unit): Modifier {
    val interaction = remember { MutableInteractionSource() }
    val held by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(if (held) .965f else 1f, spring(.78f, 660f), label = "press")
    return graphicsLayer {
            scaleX = scale
            scaleY = scale
        }
        .clickable(
            interaction,
            indication = null,
            role = Role.Button,
            enabled = enabled,
            onClick = action,
        )
}

@Composable
internal fun Modifier.glass(shape: Shape = capsule): Modifier {
    val p = ink
    return shadow(
            5.dp,
            shape,
            ambientColor = Color.Black.copy(.10f),
            spotColor = Color.Black.copy(.08f),
        )
        .clip(shape)
        .background(
            Brush.verticalGradient(
                listOf(
                    if (p.dark) Color.White.copy(.15f) else Color.White.copy(.54f),
                    if (p.dark) Color.White.copy(.085f) else Color.White.copy(.30f),
                )
            )
        )
        .border(
            .7.dp,
            Brush.verticalGradient(
                listOf(
                    Color.White.copy(if (p.dark) .24f else .95f),
                    p.text.copy(.14f),
                )
            ),
            shape,
        )
}

@Composable
internal fun Tile(
    modifier: Modifier = Modifier,
    radius: Int = 22,
    sticker: Int? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val layout = LocalLayout.current
    val p = ink
    val corners = (radius + layout.radius - 22).coerceIn(10, 34)
    val shape = RoundedCornerShape(corners.dp)
    if (layout.style.skin != null) {
        Column(
            modifier
                .fillMaxWidth()
                .framed(p, layout.style.skin, corners, layout.style.surface, sticker)
                .clip(RoundedCornerShape((corners * .65f).dp)),
            content = content,
        )
        return
    }
    val surface =
        when (layout.style.surface) {
            "outline" -> Modifier.border(1.dp, p.accent.copy(if (p.dark) .52f else .32f), shape)
            "tinted" ->
                Modifier.background(
                    Brush.linearGradient(
                        listOf(p.accent.copy(if (p.dark) .15f else .075f), p.accent.copy(0f))
                    )
                )
            else -> Modifier
        }
    Column(
        modifier
            .fillMaxWidth()
            .clip(shape)
            .background(p.card)
            .then(surface)
            .then(if (p.dark) Modifier.border(.65.dp, p.stroke, shape) else Modifier),
        content = content,
    )
}

@Composable
internal fun Rule(start: Int = 0) {
    Box(Modifier.padding(start = start.dp).fillMaxWidth().height(.6.dp).background(ink.stroke))
}

@Composable
internal fun PanelButton(
    icon: String,
    title: String,
    tint: Color = ink.text,
    size: Int = 23,
    action: () -> Unit,
) {
    Box(
        Modifier.size(46.dp, 44.dp).semantics { contentDescription = title }.press(action = action),
        contentAlignment = Alignment.Center,
    ) {
        Symbol(icon, size, tint)
    }
}

@Composable
internal fun PageBackground(welcome: Boolean = false) {
    val p = ink
    val style = LocalLayout.current.style.backdrop
    if (p.skin != null) {
        Spacer(Modifier.fillMaxSize().graphicsLayer().background(p.page).texture(p.skin.tile, p))
        return
    }
    Canvas(Modifier.fillMaxSize().graphicsLayer()) {
        drawRect(p.page)
        if (!welcome && style == "flat") return@Canvas
        if (!welcome && style == "aurora") {
            fun wash(tint: Color, center: Offset, radius: Dp) {
                drawRect(Brush.radialGradient(listOf(tint, tint.copy(0f)), center, radius.toPx()))
            }
            wash(p.accent.copy(.23f), Offset.Zero, 420.dp)
            wash(Color(0xFF32ADE6).copy(.16f), Offset(size.width, size.height * .30f), 320.dp)
            wash(p.purple.copy(.09f), Offset(0f, size.height), 320.dp)
            return@Canvas
        }
        val top = if (welcome) .075f else .125f
        drawRect(
            Brush.verticalGradient(
                listOf(p.accent.copy(top), Color.Transparent),
                endY = size.height * .51f,
            )
        )
        if (!welcome)
            drawRect(
                Brush.radialGradient(
                    listOf(p.ocean.copy(.16f), p.ocean.copy(0f)),
                    center = Offset(0f, 0f),
                    radius = 350.dp.toPx(),
                )
            )
    }
}

@Composable
internal fun Symbol(
    name: String,
    points: Int = 20,
    color: Color = ink.text,
    modifier: Modifier = Modifier,
) {
    Canvas(modifier.size(points.dp)) {
        val k = size.width / 24f
        scale(k, k, Offset.Zero) {
            val stroke = Stroke(1.7f, cap = StrokeCap.Round, join = StrokeJoin.Round)
            fun line(
                x: Number,
                y: Number,
                a: Number,
                b: Number,
                c: Color = color,
                width: Float = 1.7f,
            ) =
                drawLine(
                    c,
                    Offset(x.toFloat(), y.toFloat()),
                    Offset(a.toFloat(), b.toFloat()),
                    width,
                    StrokeCap.Round,
                )
            fun dot(x: Number, y: Number, r: Float, c: Color = color) =
                drawCircle(c, r, Offset(x.toFloat(), y.toFloat()))
            fun ring(x: Number, y: Number, r: Float) =
                drawCircle(color, r, Offset(x.toFloat(), y.toFloat()), style = stroke)
            fun path(vararg coords: Int) {
                val path = Path()
                path.moveTo(coords[0].toFloat(), coords[1].toFloat())
                for (i in 2 until coords.size step 2) path.lineTo(
                    coords[i].toFloat(),
                    coords[i + 1].toFloat(),
                )
                drawPath(path, color, style = stroke)
            }
            fun rect(x: Int, y: Int, w: Int, h: Int, fill: Boolean = false, r: Float = 2f) =
                drawRoundRect(
                    color,
                    Offset(x.toFloat(), y.toFloat()),
                    Size(w.toFloat(), h.toFloat()),
                    CornerRadius(r),
                    style = if (fill) Fill else stroke,
                )
            when (name) {
                "link" ->
                    rotate(-45f, Offset(12f, 12f)) {
                        rect(1, 8, 10, 8, r = 4f)
                        rect(13, 8, 10, 8, r = 4f)
                        line(8, 12, 16, 12)
                    }
                "undo" -> {
                    path(9, 4, 3, 10, 9, 16)
                    val curve =
                        Path().apply {
                            moveTo(3f, 10f)
                            lineTo(14f, 10f)
                            cubicTo(21f, 10f, 23f, 16f, 19f, 21f)
                        }
                    drawPath(curve, color, style = stroke)
                }
                "sun" -> {
                    ring(12, 12, 5f)
                    for (i in 0..7) rotate(i * 45f, Offset(12f, 12f)) { line(12, 1, 12, 4) }
                }
                "moon" -> {
                    val crescent =
                        Path().apply {
                            moveTo(13f, 2f)
                            cubicTo(-1f, 3f, 0f, 22f, 13f, 22f)
                            cubicTo(17f, 22f, 20f, 20f, 22f, 16f)
                            cubicTo(14f, 18f, 8f, 9f, 13f, 2f)
                        }
                    drawPath(crescent, color, style = stroke)
                }
                "pencil" -> {
                    path(3, 21, 4, 16, 17, 3, 21, 7, 8, 20, 3, 21)
                    line(14, 6, 18, 10)
                }
                "trash" -> {
                    path(5, 6, 6, 21, 18, 21, 19, 6)
                    path(9, 6, 9, 3, 15, 3, 15, 6)
                    line(3, 6, 21, 6)
                    line(10, 10, 10, 17)
                    line(14, 10, 14, 17)
                }
                "appearance" -> {
                    ring(12, 12, 9.2f)
                    drawArc(color, 90f, 180f, true, Offset(3f, 3f), Size(18f, 18f))
                }
                "globe" -> {
                    ring(12, 12, 9.2f)
                    drawOval(color, Offset(8.3f, 2.8f), Size(7.4f, 18.4f), style = Stroke(1.2f))
                    line(4, 9, 20, 9, width = 1.2f)
                    line(4, 15, 20, 15, width = 1.2f)
                }
                "agent" -> {
                    for ((y, x) in listOf(5 to 15, 12 to 8, 19 to 16)) {
                        line(2, y, x - 3, y)
                        ring(x, y, 2.6f)
                        line(x + 3, y, 22, y)
                    }
                }
                "target" -> {
                    ring(12, 12, 7f)
                    dot(12, 12, 2.3f)
                    line(12, 2, 12, 6)
                    line(12, 18, 12, 22)
                    line(2, 12, 6, 12)
                    line(18, 12, 22, 12)
                }
                "info" -> {
                    ring(12, 12, 9.75f)
                    dot(12, 7, 1.4f)
                    path(10, 11, 12, 11, 12, 17)
                    path(9, 17, 15, 17)
                }
                "server" -> {
                    for (y in listOf(4, 12)) {
                        rect(1, y, 22, 7, r = 1.6f)
                        dot(19, y + 3.5, 1f)
                    }
                }
                "hidden" -> {
                    path(3, 3, 21, 21)
                    path(4, 8, 1, 12, 5, 16, 9, 18, 13, 18, 16, 17)
                    path(9, 6, 13, 6, 18, 8, 23, 12, 20, 15)
                    drawArc(
                        color,
                        15f,
                        210f,
                        false,
                        Offset(8.5f, 8.5f),
                        Size(7f, 7f),
                        style = stroke,
                    )
                }
                "unavailable" -> {
                    ring(12, 12, 9.4f)
                    line(7, 12, 17, 12)
                }
                "more" -> {
                    ring(12, 12, 9.4f)
                    for (x in 8..16 step 4) dot(x, 12, 1.25f)
                }
                "trend" -> {
                    path(2, 3, 2, 20, 22, 20)
                    path(3, 15, 9, 9, 14, 13, 22, 6)
                    dot(9, 9, 1.7f)
                    dot(14, 13, 1.7f)
                    dot(21, 7, 1.7f)
                }
                "panels" -> {
                    path(12, 2, 22, 8, 12, 14, 2, 8, 12, 2)
                    path(2, 12, 12, 18, 22, 12)
                    path(2, 16, 12, 22, 22, 16)
                }
                "key" -> {
                    ring(12, 7, 5f)
                    dot(12, 6, 1.2f)
                    path(10, 12, 10, 20, 12, 22, 14, 20, 13, 18, 14, 16, 13, 14, 14, 12)
                }
                "user" -> {
                    ring(12, 12, 9.4f)
                    dot(12, 9, 3.4f)
                    drawArc(color, 180f, 180f, true, Offset(5f, 14f), Size(14f, 10f))
                }
                "select" -> {
                    path(8, 9, 12, 5, 16, 9)
                    path(8, 15, 12, 19, 16, 15)
                }
                "chevron" -> path(9, 5, 16, 12, 9, 19)
                "back" -> {
                    line(15, 4, 7, 12, width = 2.6f)
                    line(7, 12, 15, 20, width = 2.6f)
                }
                "downSmall" -> path(5, 9, 12, 16, 19, 9)
                "upSmall" -> path(5, 15, 12, 8, 19, 15)
                "down",
                "up",
                "in",
                "out" -> {
                    val circled = name == "in" || name == "out"
                    if (circled) dot(12, 12, 11.4f)
                    val c = if (circled) Color.White else color
                    rotate(if (name == "up" || name == "out") 180f else 0f, Offset(12f, 12f)) {
                        val bottom = if (circled) 18 else 21
                        line(12, 24 - bottom, 12, bottom, c, 1.9f)
                        line(12, bottom, 6, bottom - 6, c, 1.9f)
                        line(12, bottom, 18, bottom - 6, c, 1.9f)
                    }
                }
                "check" -> {
                    line(4, 12, 10, 18, width = 2.3f)
                    line(10, 18, 20, 6, width = 2.3f)
                }
                "plus" -> {
                    line(3, 12, 21, 12)
                    line(12, 3, 12, 21)
                }
                "close" -> {
                    line(6, 6, 18, 18, width = 2f)
                    line(6, 18, 18, 6, width = 2f)
                }
                "search" -> {
                    ring(10, 10, 7.2f)
                    line(15.4, 15.4, 21, 21, width = 2.35f)
                }
                "settings" -> {
                    val gear = Path()
                    for (i in 0..47) {
                        val a = i * PI / 24
                        val radius = if (i % 6 in 1..3) 10.6 else 8.4
                        val x = (12 + cos(a) * radius).toFloat()
                        val y = (12 + sin(a) * radius).toFloat()
                        if (i == 0) gear.moveTo(x, y) else gear.lineTo(x, y)
                    }
                    gear.close()
                    drawPath(gear, color, style = stroke)
                    ring(12, 12, 3.5f)
                }
                "home" -> {
                    rect(1, 3, 22, 8, true)
                    rect(1, 13, 22, 8, true)
                }
                "compare" -> {
                    rect(1, 9, 6, 12, true)
                    rect(9, 5, 6, 16, true)
                    rect(17, 2, 6, 19, true)
                }
                "lines" -> path(1, 12, 6, 12, 9, 2, 13, 22, 16, 7, 18, 12, 23, 12)
                "list" -> {
                    for (y in 5..19 step 7) {
                        dot(3, y, 1.4f)
                        line(8, y, 22, y)
                    }
                }
                "calendar" -> {
                    rect(2, 4, 20, 17)
                    line(2, 9, 22, 9)
                    line(7, 2, 7, 6)
                    line(17, 2, 17, 6)
                    for (y in 13..17 step 4) for (x in 7..17 step 5) dot(x, y, 1f)
                }
                "transfer" -> {
                    path(2, 9, 7, 4, 12, 9)
                    line(7, 4, 7, 20)
                    path(12, 15, 17, 20, 22, 15)
                    line(17, 4, 17, 20)
                }
                "cpu" -> {
                    rect(5, 5, 14, 14)
                    rect(9, 9, 6, 6, true, 1f)
                    for (x in 8..16 step 4) {
                        line(x, 2, x, 5)
                        line(x, 19, x, 22)
                        line(2, x, 5, x)
                        line(19, x, 22, x)
                    }
                }
                "alert" -> {
                    val triangle =
                        Path().apply {
                            moveTo(12f, 2f)
                            lineTo(23f, 21f)
                            lineTo(1f, 21f)
                            close()
                        }
                    drawPath(triangle, color)
                    line(12, 9, 12, 14, Color.White, 2f)
                    dot(12, 17, 1f, Color.White)
                }
                "offline" -> {
                    dot(12, 12, 10f)
                    line(6, 12, 18, 12, Color.White, 2f)
                }
                "clock" -> {
                    dot(12, 12, 10f)
                    line(12, 5, 12, 12, Color.White)
                    line(12, 12, 8, 12, Color.White)
                }
                "pin",
                "pinned" -> {
                    val pin =
                        Path().apply {
                            moveTo(6f, 3f)
                            lineTo(18f, 3f)
                            lineTo(15f, 6f)
                            lineTo(15f, 11f)
                            lineTo(20f, 15f)
                            lineTo(4f, 15f)
                            lineTo(9f, 11f)
                            lineTo(9f, 6f)
                            close()
                        }
                    drawPath(pin, color, style = if (name == "pinned") Fill else stroke)
                    line(12, 15, 12, 22)
                }
                "renew" -> {
                    drawArc(
                        color,
                        -45f,
                        290f,
                        false,
                        Offset(3f, 3f),
                        Size(18f, 18f),
                        style = stroke,
                    )
                    path(13, 6, 19, 5, 18, 0)
                }
                "share" -> {
                    path(8, 9, 4, 9, 4, 22, 20, 22, 20, 9, 16, 9)
                    path(7, 7, 12, 2, 17, 7)
                    line(12, 2, 12, 15)
                }
                "file" -> {
                    path(14, 2, 5, 2, 5, 22, 19, 22, 19, 7, 14, 2, 14, 7, 19, 7)
                    path(12, 10, 12, 18)
                    path(9, 15, 12, 18, 15, 15)
                }
                "dot" -> dot(12, 12, 7f)
            }
        }
    }
}
