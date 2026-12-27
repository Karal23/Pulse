package cc.pulsemonitor.pulse

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*

internal val cardMetrics =
    resources + linkedMapOf("swap" to "交换", "quota" to "流量", "utilization" to "繁忙")
internal val cardNames =
    resources + linkedMapOf("swap" to "交换空间", "quota" to "流量已用", "utilization" to "磁盘繁忙度")
internal val cardRows = linkedMapOf("speed" to "实时网速", "lines" to "最高延迟与丢包率", "plan" to "流量与到期")

@Composable
internal fun Ring(value: Double?, small: Boolean, modifier: Modifier = Modifier, digits: Int = 0) {
    val p = ink
    val amount by
        animateFloatAsState(
            ((value ?: 0.0) / 100).toFloat().coerceIn(0f, 1f),
            tween(310),
            label = "ring",
        )
    val reading = percent(value, digits)
    val diameter = if (small) 48.dp else 57.dp
    Box(
        modifier.sizeIn(maxWidth = diameter, maxHeight = diameter).aspectRatio(1f),
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.matchParentSize()) {
            val width = (if (small) 3.5f else 4.5f).dp.toPx()
            if (p.skin?.ring != null) {
                customRing(p, p.skin.ring, width, amount)
                return@Canvas
            }
            drawCircle(
                p.text.copy(.10f),
                radius = (size.minDimension - width) / 2,
                style = Stroke(width),
            )
            if (amount > 0)
                rotate(-90f) {
                    drawArc(
                        Brush.sweepGradient(*loadStops),
                        0f,
                        360f * amount,
                        false,
                        Offset(width / 2, width / 2),
                        Size(size.width - width, size.height - width),
                        style = Stroke(width, cap = StrokeCap.Round),
                    )
                }
        }
        Label(
            reading,
            (if (small) 12 else 14) - (reading.length - 4).coerceIn(0, 3),
            if (value == null) p.muted else p.text,
            semi,
        )
    }
}

@Composable
internal fun InstrumentTile(
    server: RowData,
    now: Double?,
    grid: Boolean,
    modifier: Modifier = Modifier,
    reserveSubtitle: Boolean = false,
    sticker: Int = 0,
) {
    val p = ink
    val theme = LocalLayout.current
    val style = theme.style
    val density = LocalDensity.current
    val large = density.fontScale > 1.16f
    val inline = !grid && !large && style.rows.firstOrNull() == "speed"

    // Android fallback glyphs can make a Chinese name taller than its Latin neighbour.
    // Align the reading rows without clipping accents or scaling down the text.
    fun line(height: Int): Modifier =
        if (!grid) Modifier
        else Modifier.height(with(density) { height.sp.toDp() }).wrapContentHeight(unbounded = true)
    val caption = line(15)

    Tile(modifier, 23, sticker = sticker) {
        Column(
            Modifier.fillMaxWidth()
                .padding(
                    horizontal = if (grid) 12.dp else 16.dp,
                    vertical = if (grid || !theme.compact) 13.dp else 9.dp,
                ),
            verticalArrangement =
                Arrangement.spacedBy(
                    when {
                        !theme.compact -> 12.dp
                        grid -> 7.dp
                        else -> 9.dp
                    }
                ),
        ) {
            val subtitle = server.subtitle()
            Column {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    StatusMark(server, if (grid) 14 else 16)
                    Label(
                        server.str("name"),
                        17,
                        p.text,
                        semi,
                        Modifier.weight(1f).then(line(22)),
                        maxLines = if (large) 2 else 1,
                        lettering = if (grid && server.str("name").length >= 8) 16 else 19,
                    )
                    if (server.flag("pinned")) Symbol("pinned", 15, p.accent)
                    if (!grid && !large)
                        Label(subtitle, 14, p.muted, modifier = Modifier.widthIn(max = 126.dp))
                    if (!grid) Symbol("chevron", 14, p.hint)
                }
                if (reserveSubtitle || (grid || large) && subtitle.isNotEmpty())
                    Label(
                        subtitle,
                        14,
                        p.muted,
                        modifier = Modifier.padding(start = 19.dp, top = 2.dp).then(line(18)),
                    )
            }
            val online = server.flag("online")
            if (online) {
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(if (grid) 6.dp else 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    for (key in style.metrics) {
                        val value = server.num(if (key == "quota") "percent" else key)
                        val ring = style.gauge == "ring" && !large
                        Column(
                            Modifier.weight(1f).clearAndSetSemantics {
                                contentDescription = cardNames.getValue(key) + " " + percent(value)
                            },
                            horizontalAlignment =
                                if (grid || ring) Alignment.CenterHorizontally else Alignment.Start,
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            if (ring) Ring(value, grid)
                            Label(
                                cardMetrics.getValue(key),
                                if (grid) 12 else 13,
                                if (p.skin == null) p.muted else p.text,
                                modifier = caption,
                                lettering = if (grid) 14 else 16,
                            )
                            if (!ring) {
                                Label(
                                    percent(value),
                                    if (grid) 15 else 17,
                                    if ((value ?: 0.0) >= 90.0) p.amber else p.text,
                                    semi,
                                    modifier = line(19),
                                )
                                if (style.gauge != "value") Meter(value)
                            }
                        }
                    }
                    if (inline) {
                        Box(Modifier.width(.6.dp).height(44.dp).background(p.stroke))
                        Column(
                            Modifier.width(109.dp),
                            verticalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            Rates(server, false)
                        }
                    }
                }
            } else {
                if (grid && p.skin?.offline != null && p.skin.illustrations) {
                    FlowRow(
                        Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Label("离线", 14, p.danger, semi)
                        Label(ageText(server.num("updated"), now), 13, p.muted)
                    }
                    ThemeIllustration(
                        p.skin.offline,
                        Modifier.height(65.dp).align(Alignment.CenterHorizontally),
                        live = false,
                    )
                } else {
                    Label("离线", 14, p.danger, semi)
                    Label(ageText(server.num("updated"), now), 13, p.muted)
                }
            }
            for (row in style.rows) {
                when (row) {
                    "speed" ->
                        if (online && !inline)
                            FlowRow(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Rates(server, grid)
                            }
                    "lines" ->
                        if (online) {
                            val probes = server.rows("lines").filter { it.flag("active") }
                            val delay = probes.mapNotNull { it.num("ping") }.maxOrNull()
                            val loss = probes.mapNotNull { it.num("loss") }.maxOrNull()
                            val latencyOnly = server.flag("latencyOnly")
                            val delayText = delay?.let { decimal(it, 0) + " ms" } ?: "—"
                            FlowRow(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Symbol("lines", 15, p.muted)
                                    Label(
                                        if (latencyOnly) " 最高延迟" else " $delayText",
                                        if (grid) 12 else 13,
                                        p.muted,
                                        modifier = caption,
                                    )
                                }
                                Label(
                                    if (latencyOnly) delayText else "丢包 " + percent(loss, 1),
                                    if (grid) 12 else 13,
                                    if ((loss ?: 0.0) > 0) p.amber else p.muted,
                                    modifier = caption,
                                )
                            }
                        }
                    "plan" ->
                        if (server.has("days") || server.has("limit"))
                            FlowRow(
                                Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                maxItemsInEachRow = if (grid || large) 1 else 2,
                                verticalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                if (server.has("limit")) {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Symbol("transfer", 13, p.muted)
                                        Label(
                                            " " + server.balance(),
                                            if (grid) 12 else 13,
                                            server.balanceInk(p),
                                            medium,
                                            modifier = caption,
                                        )
                                    }
                                }
                                if (server.has("days")) {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        val color = server.expiryInk(p)
                                        Symbol("calendar", 13, color)
                                        Label(
                                            " " + server.str("countdown"),
                                            if (grid) 12 else 13,
                                            color,
                                            medium,
                                            modifier = caption,
                                        )
                                    }
                                }
                            }
                }
            }
        }
    }
}

@Composable
private fun Rates(server: RowData, grid: Boolean) {
    for (key in directions.keys) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Symbol(key, if (grid) 12 else 15, if (key == "down") ink.seriesBlue else ink.indigo)
            val text = speed(server.num(key))
            Label(
                if (grid) text.replace(" ", "") else " $text",
                if (grid) 12 else 15,
                ink.text,
                medium,
            )
        }
    }
}
