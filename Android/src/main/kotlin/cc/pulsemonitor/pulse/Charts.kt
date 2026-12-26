package cc.pulsemonitor.pulse

import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.input.pointer.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import kotlin.math.*

internal fun Modifier.scrub(
    count: Int,
    select: ((Int) -> Unit)?,
    dates: List<Double?> = emptyList(),
    bins: Boolean = false,
): Modifier {
    if (select == null || count < 1) return this
    fun position(x: Float, width: Int) =
        if (bins) (x / width * count).toInt().coerceIn(0, count - 1)
        else sampleIndex(x / width, count, dates)
    return pointerInput(count, dates) {
            detectTapGestures { select(position(it.x, size.width)) }
        }
        .pointerInput(count, dates) {
            // Yield vertical gestures to the scrollable parent until horizontal slop wins.
            detectHorizontalDragGestures(onDragStart = { select(position(it.x, size.width)) }) {
                change,
                _ ->
                select(position(change.position.x, size.width))
            }
        }
}

internal fun sampleIndex(value: Float, count: Int, dates: List<Double?>): Int {
    val fraction = value.coerceIn(0f, 1f)
    val start = dates.firstOrNull()
    val end = dates.lastOrNull()
    if (start == null || end == null || end <= start || dates.size != count) {
        return (fraction * max(0, count - 1)).roundToInt()
    }
    val time = start + fraction * (end - start)
    val index = dates.binarySearch(time)
    if (index >= 0) return index
    val next = (-index - 1).coerceIn(1, count - 1)
    val previous = dates[next - 1] ?: return next
    return if (time - previous <= (dates[next] ?: end) - time) next - 1 else next
}

@Composable
internal fun Spark(
    traces: List<List<Double?>>,
    colors: List<Color>,
    height: Int,
    maximum: Double? = null,
    baseline: Double? = null,
    cursor: Int? = null,
    grid: Boolean = true,
    fill: Boolean = false,
    markers: Boolean = true,
    selected: Int? = null,
    select: ((Int) -> Unit)? = null,
    timestamps: List<Double?> = emptyList(),
    mirrored: Boolean = false,
) {
    val p = ink
    val style = LocalLayout.current.style.history
    val count = traces.maxOfOrNull { it.size } ?: 0
    val valid = remember(traces) { traces.flatten().filterNotNull() }
    val low = baseline ?: ((valid.minOrNull() ?: 0.0) * .88).coerceAtLeast(0.0)
    val high = maximum ?: max(low + 1.0, (valid.maxOrNull() ?: 1.0) * 1.10)
    val gap =
        remember(timestamps) {
            val steps = timestamps.filterNotNull().zipWithNext { a, b -> b - a }.sorted()
            max(180.0, 3.0 * (steps.getOrNull(steps.size / 2) ?: 60.0))
        }
    val callback by rememberUpdatedState(select)
    val clipping =
        if (select == null) Modifier
        else Modifier.scrub(count, { callback?.invoke(it) }, timestamps)
    Canvas(
        Modifier.fillMaxWidth().height(height.dp).then(clipping).semantics {
            contentDescription = if (valid.isEmpty()) "暂无历史" else "趋势图，共 $count 个采样点"
        }
    ) {
        val inset = if (markers) 4.dp.toPx() else 1.dp.toPx()
        val yInset = if (height >= 45) 5.dp.toPx() else 2.dp.toPx()
        val w = size.width - 2 * inset
        val h = size.height - 2 * yInset
        val start = timestamps.firstOrNull() ?: 0.0
        val end = timestamps.lastOrNull() ?: start
        fun x(index: Int): Float {
            val time = timestamps.getOrNull(index)
            val fraction =
                if (time != null && end > start) ((time - start) / (end - start)).toFloat()
                else index.toFloat() / max(1, count - 1)
            return inset + w * fraction.coerceIn(0f, 1f)
        }
        fun point(index: Int, value: Double, slot: Int): Offset {
            val v = ((value - low) / max(.0001, high - low)).toFloat().coerceIn(0f, 1f)
            val fraction = if (!mirrored) 1 - v else if (slot == 0) .5f + v / 2 else .5f - v / 2
            return Offset(x(index), yInset + h * fraction)
        }
        val fine = PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 2.dp.toPx()))
        if (grid) {
            val steps = if (height >= 100 || mirrored) 4 else 2
            for (i in 0..steps) {
                val y = yInset + h * i / steps
                drawLine(
                    p.stroke,
                    Offset(inset, y),
                    Offset(inset + w, y),
                    .6.dp.toPx(),
                    pathEffect = if (height > 100) fine else null,
                )
            }
            for (i in 0..4) {
                val x = inset + w * i / 4
                drawLine(
                    p.stroke,
                    Offset(x, yInset),
                    Offset(x, yInset + h),
                    .5.dp.toPx(),
                    pathEffect = fine,
                )
            }
        }
        if (cursor != null && cursor in 0 until count) {
            drawLine(
                p.text.copy(.55f),
                Offset(x(cursor), 0f),
                Offset(x(cursor), size.height),
                .85.dp.toPx(),
            )
        }
        traces.forEachIndexed { slot, values ->
            val c =
                colors[slot % colors.size].let {
                    if (selected != null && slot != selected) it.copy(.34f) else it
                }
            val outline = Path()
            var first: Offset? = null
            var last: Offset? = null
            fun finish() {
                val a = first ?: return
                val b = last ?: return
                if (a == b) drawCircle(c, 1.15.dp.toPx(), a)
                else {
                    if (fill || style == "area") {
                        val base = if (mirrored) size.height * .5f else yInset + h
                        val area =
                            Path().apply {
                                addPath(outline)
                                lineTo(b.x, base)
                                lineTo(a.x, base)
                                close()
                            }
                        val start = if (mirrored && slot == 0) size.height else 0f
                        val alpha = (if (style == "area") .29f else .20f) * c.alpha
                        drawPath(
                            area,
                            Brush.verticalGradient(listOf(c.copy(alpha), c.copy(0f)), start, base),
                        )
                    }
                    drawPath(
                        outline,
                        c,
                        style =
                            Stroke(
                                (if (height > 90 || selected == slot) 2f else 1.45f).dp.toPx(),
                                cap = StrokeCap.Round,
                                join = StrokeJoin.Round,
                            ),
                    )
                }
                outline.reset()
                first = null
                last = null
            }
            values.forEachIndexed { i, v ->
                if (
                    i > 0 &&
                        timestamps.isNotEmpty() &&
                        (timestamps.getOrNull(i) ?: 0.0) - (timestamps.getOrNull(i - 1) ?: 0.0) >
                            gap
                )
                    finish()
                if (v == null) finish()
                else {
                    val pos = point(i, v, slot)
                    if (first == null) {
                        outline.moveTo(pos.x, pos.y)
                        first = pos
                    } else {
                        if (style == "step") last?.let { outline.lineTo(pos.x, it.y) }
                        outline.lineTo(pos.x, pos.y)
                    }
                    last = pos
                }
            }
            finish()
            val mark = cursor ?: values.lastIndex
            if (mark >= 0 && markers && (selected == null || selected == slot)) {
                val value = values.getOrNull(mark)
                if (value != null) {
                    val pos = point(mark, value, slot)
                    val r = (if (cursor == null) 2.85f else 4.6f).dp.toPx()
                    if (cursor != null) drawCircle(p.card, r + 1.1.dp.toPx(), pos)
                    when (slot % 3) {
                        1 ->
                            rotate(45f, pos) {
                                drawRect(
                                    c,
                                    pos - Offset(r * .85f, r * .85f),
                                    Size(1.7f * r, 1.7f * r),
                                )
                            }
                        2 ->
                            drawRoundRect(
                                c,
                                pos - Offset(r, r),
                                Size(r * 2, r * 2),
                                CornerRadius(.8.dp.toPx()),
                            )
                        else -> drawCircle(c, r, pos)
                    }
                }
            }
        }
    }
}

@Composable
internal fun LossStrip(
    values: List<Double?>,
    color: Color,
    cursor: Int? = null,
    small: Boolean = false,
) {
    val p = ink
    Canvas(Modifier.fillMaxWidth().height(if (small) 8.dp else 10.dp)) {
        if (values.isEmpty()) return@Canvas
        val step = size.width / values.size
        val y = size.height / 2
        values.forEachIndexed { index, value ->
            val height = (if ((value ?: 0.0) > 0) 7 else 3).dp.toPx()
            val tint =
                when {
                    value == null -> p.stroke
                    value >= 100 -> p.danger
                    value > 0 -> p.amber
                    small -> p.ocean.copy(.67f)
                    else -> color.copy(.31f)
                }
            val x = step * index
            val width = max(1f, step - if (small) 1f else 0f)
            drawRoundRect(tint, Offset(x, y - height / 2), Size(width, height), CornerRadius(1f))
            if (cursor == index)
                drawRoundRect(
                    p.text,
                    Offset(x, y - size.height / 2),
                    Size(width, size.height),
                    CornerRadius(1f),
                    style = Stroke(.8.dp.toPx()),
                )
        }
    }
}
