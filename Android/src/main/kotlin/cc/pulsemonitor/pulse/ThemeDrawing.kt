package cc.pulsemonitor.pulse

import android.graphics.Typeface
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.*
import androidx.core.graphics.toColorInt
import org.json.JSONArray
import org.json.JSONObject

internal val LocalLettering = staticCompositionLocalOf<FontFamily?> { null }

@Composable
internal fun titleFont(skin: ThemeSkin?): FontFamily? {
    val assets = LocalContext.current.assets
    return remember(assets, skin?.font) {
        when (skin?.font) {
            "handwritten" -> FontFamily(Typeface.createFromAsset(assets, "PulseInk.ttf"))
            "rounded" -> FontFamily(Typeface.create("sans-serif-rounded", Typeface.NORMAL))
            "serif" -> FontFamily.Serif
            else -> null
        }
    }
}

// PulseCore checks the schema, colors and geometry before this model is built.
// Keep the unedited vector data intact when changing an editor option.
internal data class ThemeSkin(
    private val elements: String,
    val font: String,
    val border: Double,
    val illustrations: Boolean,
) {
    constructor(
        data: RowData
    ) : this(
        JSONObject(data.toString())
            .apply {
                remove("font")
                remove("border")
                remove("illustrations")
            }
            .toString(),
        data.getString("font"),
        data.getDouble("border"),
        data.getBoolean("illustrations"),
    )

    private val source = JSONObject(elements)

    fun json() =
        JSONObject(elements)
            .put("font", font)
            .put("border", border)
            .put("illustrations", illustrations)

    fun color(key: String, dark: Boolean): Color {
        val pair =
            if (key.toIntOrNull() != null) source.getJSONArray("palette").getJSONArray(key.toInt())
            else source.getJSONArray(key)
        return Color(pair.getString(if (dark) 1 else 0).toColorInt())
    }

    val accents = source.getJSONArray("palette").length()
    val tint = source.getDouble("tint").toFloat()
    val shadow = source.getDouble("shadow").toFloat()
    val ring = source.optJSONArray("ring")?.let(::Curve)
    val frame = source.optJSONArray("frame")?.let(::Curve)
    val mark = source.optJSONArray("mark")?.let(::Curve)
    val tile = source.optJSONObject("tile")?.let(::Drawing)
    val banner = source.optJSONObject("banner")?.let(::Drawing)
    val offline = source.optJSONObject("offline")?.let(::Drawing)
    val badge = source.optJSONObject("badge")?.let(::Drawing)
    val header
        get() = banner?.takeIf { illustrations }
}

internal class Curve(data: JSONArray) {
    private val points =
        List(data.length()) { i ->
            val row = data.getJSONArray(i)
            FloatArray(row.length()) { j -> row.getDouble(j).toFloat() }
        }

    fun path(width: Float = 1f, height: Float = 1f, radius: Float? = null): Path {
        // Keep corner caps intact when resizing a card's unit-square frame.
        fun axis(f: Float, length: Float): Float {
            if (radius == null) return f * length
            val cap = minOf(radius, length * .4f)
            if (f <= .1f) return cap * f * 10
            if (f >= .9f) return length - cap * (1 - f) * 10
            return cap + (length - cap * 2) * (f - .1f) / .8f
        }
        return Path().apply {
            for ((i, row) in points.withIndex()) {
                fun v(index: Int) = axis(row[index], if (index % 2 == 0) width else height)
                when (row.size) {
                    2 -> if (i == 0) moveTo(v(0), v(1)) else lineTo(v(0), v(1))
                    4 -> quadraticTo(v(0), v(1), v(2), v(3))
                    6 -> cubicTo(v(0), v(1), v(2), v(3), v(4), v(5))
                }
            }
        }
    }
}

internal class Drawing(data: RowData) {
    val width = data.getDouble("width").toFloat()
    val height = data.getDouble("height").toFloat()
    val drift = data.optDouble("drift", 0.0).toFloat()
    val tilt = data.optDouble("tilt", 0.0).toFloat()

    private class Line(row: RowData) {
        val path = Curve(row.getJSONArray("path")).path()
        val fill = row.str("fill")
        val stroke = row.str("stroke")
        val width = row.optDouble("width", 1.0).toFloat()
        val opacity = row.optDouble("opacity", 1.0).toFloat()
        val dark = if (!row.isNull("dark")) row.getBoolean("dark") else null
        val floats = row.optBoolean("floats")
    }

    private val lines = data.rows("paths").map(::Line)
    val movable = lines.any { it.floats }

    fun paint(scope: DrawScope, p: Ink, index: Int = 0, floating: Boolean = false) {
        fun pigment(id: String) =
            when (id) {
                "ink" -> p.text
                "secondary" -> p.muted
                "card" -> p.card
                "page" -> p.page
                "accent" -> p.accent
                "tint" -> p.marker(index)
                else -> p.marker(id.toInt())
            }
        for (line in lines) {
            if ((line.dark != null && line.dark != p.dark) || line.floats != floating) continue
            if (line.fill.isNotEmpty())
                scope.drawPath(line.path, pigment(line.fill).copy(line.opacity))
            if (line.stroke.isNotEmpty()) {
                val alpha = if (line.fill.isEmpty()) line.opacity else 1f
                scope.drawPath(
                    line.path,
                    pigment(line.stroke).copy(alpha),
                    style = Stroke(line.width, cap = StrokeCap.Round, join = StrokeJoin.Round),
                )
            }
        }
    }
}

internal fun Modifier.texture(tile: Drawing?, p: Ink): Modifier =
    if (tile == null) this
    else
        drawWithCache {
            // Record one repeat. The background doesn't change with metric samples.
            val w = (tile.width * density).toInt()
            val h = (tile.height * density).toInt()
            val stamp = ImageBitmap(w, h)
            CanvasDrawScope().draw(
                this,
                layoutDirection,
                Canvas(stamp),
                Size(w.toFloat(), h.toFloat()),
            ) {
                scale(density, density, Offset.Zero) { tile.paint(this, p) }
            }
            val brush = ShaderBrush(ImageShader(stamp, TileMode.Repeated, TileMode.Repeated))
            onDrawBehind { drawRect(brush) }
        }

internal fun Modifier.framed(
    p: Ink,
    skin: ThemeSkin,
    radius: Int,
    surface: String,
    sticker: Int?,
): Modifier = drawWithCache {
    val w = size.width / density - 2f
    val h = size.height / density - 2f
    val path =
        skin.frame?.path(w, h, radius.toFloat())
            ?: Path().apply {
                addRoundRect(RoundRect(Rect(0f, 0f, w, h), CornerRadius(radius.toFloat())))
            }
    val line = if (surface == "outline") p.accent else p.text.copy(if (p.dark) .68f else .90f)
    val shadow = p.text.copy(if (p.dark) .13f else .18f)
    val pen = Stroke(skin.border.toFloat(), cap = StrokeCap.Round, join = StrokeJoin.Round)
    onDrawBehind {
        scale(density, density, Offset.Zero) {
            translate(1f, 1f) {
                if (skin.shadow > 0f)
                    translate(skin.shadow * .66f, skin.shadow) { drawPath(path, shadow) }
                drawPath(path, p.card)
                if (surface == "tinted" && sticker != null)
                    drawPath(path, p.marker(sticker).copy(skin.tint * if (p.dark) .7f else 1f))
                if (skin.border > 0) drawPath(path, line, style = pen)
                val badge = skin.badge
                if (sticker != null && skin.illustrations && badge != null) {
                    translate(w - 17f - badge.width, -badge.height / 3f) {
                        rotate(
                            if (sticker % 2 == 0) -badge.tilt else badge.tilt,
                            Offset(badge.width / 2, badge.height / 2),
                        ) {
                            badge.paint(this, p, sticker)
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun Modifier.marked(index: Int = 0): Modifier {
    val p = ink
    val mark = p.skin?.mark ?: return this
    val tint = p.marker(index)
    return drawWithCache {
        val h = 10.dp.toPx()
        val path = mark.path(size.width + 6.dp.toPx(), h)
        onDrawBehind {
            translate(-3.dp.toPx(), size.height - h - 1.dp.toPx()) {
                drawPath(path, tint.copy(.46f))
            }
        }
    }
}

internal fun DrawScope.customRing(p: Ink, curve: Curve, width: Float, amount: Float) {
    val span = size.minDimension - width
    fun shape(side: Float) =
        curve.path(side, side).apply {
            translate(Offset((size.width - side) / 2f, (size.height - side) / 2f))
        }
    val ring = shape(span)
    drawPath(ring, p.text.copy(.23f), style = Stroke(width * .76f))
    if (amount > 0) {
        val progress = Path()
        val measure = PathMeasure()
        measure.setPath(ring, false)
        measure.getSegment(0f, measure.length * amount, progress)
        progress.transform(
            Matrix().apply {
                translate(center.x, center.y)
                rotateZ(90f)
                translate(-center.x, -center.y)
            }
        )
        rotate(-90f) {
            drawPath(
                progress,
                Brush.sweepGradient(*loadStops),
                style = Stroke(width, cap = StrokeCap.Round),
            )
        }
    }
    val outline = p.skin?.border?.toFloat() ?: 0f
    if (outline > 0f)
        drawPath(
            shape(span + .92f * width),
            p.text.copy(.66f),
            style = Stroke(outline.dp.toPx() * .58f),
        )
}

@Composable
internal fun ThemeIllustration(
    drawing: Drawing,
    modifier: Modifier = Modifier,
    live: Boolean = true,
) {
    val p = ink
    val lift = remember(drawing) { Animatable(0f) }
    LaunchedEffect(live, drawing) {
        if (
            live &&
                drawing.movable &&
                drawing.drift > 0f &&
                android.animation.ValueAnimator.areAnimatorsEnabled()
        )
            lift.animateTo(
                1f,
                infiniteRepeatable(tween(3800, easing = FastOutSlowInEasing), RepeatMode.Reverse),
            )
        else lift.snapTo(0f)
    }
    Box(
        modifier.aspectRatio(drawing.width / drawing.height).graphicsLayer {
            rotationZ = -drawing.tilt
        }
    ) {
        for (floating in listOf(false, true)) {
            if (floating && !drawing.movable) continue
            Canvas(
                Modifier.matchParentSize().graphicsLayer {
                    if (floating) translationY = -drawing.drift.dp.toPx() * lift.value
                }
            ) {
                scale(size.width / drawing.width, size.height / drawing.height, Offset.Zero) {
                    drawing.paint(this, p, floating = floating)
                }
            }
        }
    }
}
