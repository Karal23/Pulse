package cc.pulsemonitor.pulse

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.*
import androidx.compose.ui.unit.*
import androidx.lifecycle.repeatOnLifecycle
import kotlin.math.*
import kotlinx.coroutines.delay

internal data class LineFocus(
    val probe: String,
    val start: Double?,
    val duration: Double,
    val latency: Double? = null,
    val loss: Double? = null,
) {
    val range
        get() =
            if (start == null) ""
            else timeText(start, "HH:mm") + " – " + timeText(start + duration, "HH:mm")
}

internal data class LineSelection(val snapshot: RowData, val index: Int)

internal fun RowData.reading(key: String, cursor: Int?): Double? =
    if (cursor == null) num(key)
    else optJSONArray(key + "History")?.optDouble(cursor, Double.NaN)?.takeIf(Double::isFinite)

internal data class LossCoverage(
    val hosts: Int,
    val affected: Int,
    val observed: Int,
    val fullLoss: Int,
)

// PulseCore omits live readings for inactive probes. An absent reading is not zero loss.
internal fun lossCoverage(groups: List<List<RowData>>, cursor: Int?): LossCoverage {
    var hosts = 0
    var affected = 0
    var observed = 0
    var fullLoss = 0
    for (group in groups) {
        val before = affected
        for (line in group) {
            val loss = line.reading("loss", cursor) ?: continue
            observed++
            if (loss > 0) affected++
            if (loss >= 100) fullLoss++
        }
        if (affected > before) hosts++
    }
    return LossCoverage(hosts, affected, observed, fullLoss)
}

@Composable
internal fun Lines(
    model: PulseModel,
    query: String,
    list: LazyListState,
    selected: LineSelection?,
    refresh: Int,
    active: Boolean,
    choose: (LineSelection?) -> Unit,
    open: (RowData, LineFocus) -> Unit,
) {
    val p = ink
    val live = model.state
    val data = selected?.snapshot ?: live
    val cursor = selected?.index
    val haptics = LocalHapticFeedback.current
    // History can arrive after the first composition. Capture the snapshot visible
    // when the gesture starts, then stay on it as live readings refresh.
    val callback by rememberUpdatedState { index: Int ->
        if (index != cursor) {
            haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
            choose(LineSelection(data, index))
        }
    }
    val all =
        remember(data, query) {
            data.rows("servers").filter {
                (it.str("name") +
                        it.subtitle() +
                        it.rows("lines").joinToString { line -> line.str("label") })
                    .contains(query, true)
            }
        }
    val order =
        remember(all.map { it.str("id") }.toSet(), refresh) {
            all.associate { node ->
                node.str("id") to
                    when {
                        !node.flag("online") -> 5
                        node.hasLoss() -> 0
                        node.rising() -> 1
                        node.rows("lines").isEmpty() -> 4
                        node.rows("lines").any { line ->
                            line.series("lossHistory").any { (it ?: 0.0) > 0 }
                        } -> 2
                        else -> 3
                    }
            }
        }
    val hosts = remember(all, order) { all.sortedBy { order[it.str("id")] } }
    val groups = remember(all) { all.map { it.rows("lines") }.filter { it.isNotEmpty() } }
    val latencyOnly = all.isNotEmpty() && all.all { it.flag("latencyOnly") }
    val dates = remember(data) { data.series("intervals") }
    val start = cursor?.let { dates.getOrNull(it) }
    val duration = data.num("intervalSeconds") ?: 0.0
    val range =
        if (start == null) ""
        else
            timeText(start, if (duration * dates.size > 86400) "M/d HH:mm" else "HH:mm") +
                " – " +
                timeText(start + duration, "HH:mm")
    val history = remember(groups, dates.size) { dates.indices.map { lossCoverage(groups, it) } }
    val current = remember(groups) { lossCoverage(groups, null) }
    val coverage = cursor?.let { history.getOrNull(it) } ?: current
    val affected = coverage.hosts
    val foreground = androidx.lifecycle.compose.LocalLifecycleOwner.current
    var failed by remember { mutableIntStateOf(0) }
    var lastRefresh by remember { mutableIntStateOf(refresh) }
    var retry by remember { mutableIntStateOf(0) }
    var lastRetry by remember { mutableIntStateOf(0) }
    val pending =
        remember(live) {
            live
                .rows("servers")
                .filter { it.str("kind") != "CF-Server-Monitor" }
                .map { it.str("id") }
                .toSet()
        }
    LaunchedEffect(active, foreground, pending, refresh, retry) {
        if (!active) return@LaunchedEffect
        foreground.lifecycle.repeatOnLifecycle(androidx.lifecycle.Lifecycle.State.STARTED) {
            if (pending.isNotEmpty()) {
                while (true) {
                    val force = lastRefresh != refresh || retry != lastRetry
                    lastRefresh = refresh
                    failed =
                        model
                            .perform("lines", mapOf("force" to force.toString()))
                            ?.optInt("failedLines") ?: 0
                    lastRetry = retry
                    delay(65000)
                }
            }
        }
    }
    val stacked = LocalDensity.current.fontScale > 1.18f
    LazyColumn(
        Modifier.fillMaxSize(),
        state = list,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 124.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (groups.isNotEmpty() || failed > 0)
            item("summary") {
                Column(Modifier.fillMaxWidth().padding(horizontal = 6.dp)) {
                    val raised = if (latencyOnly) groups.sumOf { group -> group.count { it.flag("elevated") } } else 0
                    val tint = if (affected > 0) p.amber else p.ocean
                    FlowRow(
                        Modifier.fillMaxWidth().heightIn(min = 36.dp),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        itemVerticalAlignment = Alignment.CenterVertically,
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            if (!latencyOnly) {
                                if (cursor == null) Orb(tint) else Symbol("clock", 20, p.accent)
                                Spacer(Modifier.width(7.dp))
                            }
                            Label(
                                when {
                                    latencyOnly -> "${groups.sumOf { it.size }} 条线路"
                                    coverage.observed == 0 -> "暂无丢包读数"
                                    affected == 0 -> "未发现丢包"
                                    else -> "$affected 台有丢包"
                                },
                                19,
                                if (affected == 0) p.text else p.amber,
                                semi,
                                Modifier.marked(),
                                lettering = 22,
                            )
                            if (raised > 0) Label("  $raised 条延迟升高", 14, p.amber)
                        }
                        if (latencyOnly) Label("近 ${decimal(duration * dates.size / 3600)} 小时", 14, p.muted)
                        if (coverage.observed > 0)
                            Label("${coverage.affected}/${coverage.observed} 条线路", 14, p.muted)
                    }
                    if (history.any { it.observed > 0 }) {
                        Canvas(
                            Modifier.fillMaxWidth()
                                .height(72.dp)
                                .semantics {
                                    contentDescription = "丢包历史"
                                    stateDescription = range.ifBlank { "最新" }
                                    progressBarRangeInfo =
                                        ProgressBarRangeInfo(
                                            (cursor ?: history.lastIndex).toFloat(),
                                            0f..history.lastIndex.toFloat(),
                                            max(0, history.size - 2),
                                        )
                                    setProgress { target ->
                                        callback(target.roundToInt().coerceIn(history.indices))
                                        true
                                    }
                                }
                                .scrub(history.size, { callback(it) }, bins = true)
                        ) {
                            val step = size.width / history.size
                            val width = step * .62f
                            val maxValue =
                                (history.maxOfOrNull { it.affected } ?: 1).coerceAtLeast(1)
                            history.forEachIndexed { index, item ->
                                val hits = item.affected
                                val h =
                                    if (hits == 0) 4.dp.toPx()
                                    else hits.toFloat() / maxValue * (size.height - 26.dp.toPx())
                                val tintBar =
                                    when {
                                        item.observed == 0 -> p.hint
                                        item.fullLoss > 0 -> p.danger
                                        hits > 0 -> p.amber
                                        else -> p.ocean
                                    }
                                if (cursor == index)
                                    drawRoundRect(
                                        p.accent.copy(.13f),
                                        Offset(index * step, 6.dp.toPx()),
                                        Size(step, size.height - 16.dp.toPx()),
                                        CornerRadius(4.dp.toPx()),
                                    )
                                drawRoundRect(
                                    tintBar.copy(
                                        if (cursor == null || cursor == index) 1f else .55f
                                    ),
                                    Offset(
                                        (index + .5f) * step - width / 2,
                                        size.height - 14.dp.toPx() - h,
                                    ),
                                    Size(width, h),
                                    CornerRadius(3.5.dp.toPx()),
                                )
                            }
                        }
                        FlowRow(
                            Modifier.fillMaxWidth().heightIn(min = 38.dp).padding(bottom = 6.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            itemVerticalAlignment = Alignment.CenterVertically,
                        ) {
                            if (start != null) {
                                Label(range, 13, p.muted)
                                if (coverage.fullLoss > 0)
                                    Label("${coverage.fullLoss} 条全丢包", 13, p.danger)
                                else Label("历史采样", 13, p.muted)
                            } else {
                                val last = history.last()
                                Label(
                                    if (last.observed > 0 && last.affected != coverage.affected)
                                        "末段 ${last.affected} 条丢包"
                                    else "近 ${decimal(duration*dates.size/3600)} 小时",
                                    13,
                                    p.muted,
                                )
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    for ((name, color) in
                                        listOf(
                                            "无丢包" to p.ocean,
                                            "丢包" to p.amber,
                                            "全丢包" to p.danger,
                                            "缺测" to p.hint,
                                        )) {
                                        Spacer(Modifier.width(7.dp))
                                        Box(
                                            Modifier.size(
                                                    8.dp,
                                                    if (color == p.ocean || color == p.hint) 3.dp
                                                    else 9.dp,
                                                )
                                                .background(color, capsule)
                                        )
                                        Spacer(Modifier.width(3.dp))
                                        Label(name, 11, p.muted)
                                    }
                                }
                            }
                        }
                    } else if (groups.isNotEmpty() && !latencyOnly) {
                        Label("面板未提供丢包历史", 13, p.muted, modifier = Modifier.padding(bottom = 10.dp))
                    }
                    if (failed > 0)
                        Label(
                            "$failed 台线路读取失败，轻点重试",
                            13,
                            p.amber,
                            modifier = Modifier.press { retry++ }.padding(vertical = 10.dp),
                        )
                }
            }
        if (groups.isNotEmpty() || query.isNotEmpty())
            items(hosts, key = { it.str("id") }) { host ->
                val probes = remember(host) { host.rows("lines") }
                val traces = remember(probes) { probes.map { it.series("pingHistory") } }
                val scale =
                    remember(traces) {
                        val measured = traces.flatten().filterNotNull()
                        val low = max(0.0, (measured.minOrNull() ?: 0.0) - 5)
                        low to max(low + 10, (measured.maxOrNull() ?: 0.0) + 5)
                    }
                Tile {
                    Column(Modifier.padding(horizontal = 16.dp, vertical = 7.dp)) {
                        Row(
                            Modifier.fillMaxWidth().heightIn(min = 43.dp).press {
                                open(host, LineFocus("", null, 0.0))
                            },
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Label(
                                host.str("name"),
                                17,
                                p.text,
                                semi,
                                Modifier.weight(1f),
                                maxLines = if (stacked) 3 else 2,
                                lettering = 19,
                            )
                            when {
                                !host.flag("online") -> Label("离线", 13, p.danger, medium)
                                probes.isEmpty() -> Label("暂无读数", 13, p.muted)
                                !stacked -> {
                                    Label(
                                        "延迟",
                                        13,
                                        p.muted,
                                        modifier = Modifier.width(75.dp),
                                        align = TextAlign.End,
                                    )
                                    if (!host.flag("latencyOnly")) Label(
                                        "丢包率",
                                        13,
                                        p.muted,
                                        modifier = Modifier.width(59.dp),
                                        align = TextAlign.End,
                                    )
                                }
                            }
                        }
                        probes.forEachIndexed { index, line ->
                            Rule()
                            SurveyRow(
                                line,
                                traces[index],
                                scale,
                                p.lines[index % p.lines.size],
                                cursor,
                                stacked,
                                host.flag("latencyOnly"),
                            ) { ping, missed ->
                                open(
                                    host,
                                    LineFocus(line.str("probe"), start, duration, ping, missed),
                                )
                            }
                        }
                    }
                }
            }
        if (hosts.isEmpty() || (query.isEmpty() && groups.isEmpty()))
            item("none") {
                Label(
                    if (query.isNotEmpty()) "没有匹配的服务器" else "暂无线路读数",
                    16,
                    p.muted,
                    modifier = Modifier.fillMaxWidth().padding(20.dp),
                    align = TextAlign.Center,
                )
            }
    }
}

// A probe only has a comparable scale with other probes on its own host.
// Keep inactive channels visible so the historical selection still has a row.
@Composable
private fun SurveyRow(
    line: RowData,
    trace: List<Double?>,
    scale: Pair<Double, Double>,
    colour: Color,
    cursor: Int?,
    stacked: Boolean,
    latencyOnly: Boolean,
    open: (Double?, Double?) -> Unit,
) {
    val p = ink
    val losses = remember(line) { line.series("lossHistory") }
    val ping = line.reading("ping", cursor)
    val loss = line.reading("loss", cursor)
    val lost = (loss ?: 0.0) >= 100
    val historical = cursor == null && !line.flag("active")
    val raised =
        if (cursor == null) line.flag("elevated")
        else line.optJSONArray("elevatedHistory")?.optBoolean(cursor) == true
    val latency = latencyText(ping, loss, raised)
    val lineName = line.str("label")
    val latencyColour =
        when {
            lost -> p.danger
            raised -> p.amber
            else -> p.text
        }
    val lossColour =
        when {
            loss == null || loss == 0.0 -> p.muted
            lost -> p.danger
            else -> p.amber
        }
    val lossText = percent(loss, 1)
    val action =
        Modifier.fillMaxWidth()
            .heightIn(min = 52.dp)
            .press { open(ping, loss) }
            .padding(vertical = if (stacked) 9.dp else 4.dp)
    @Composable
    fun Trend() {
        Column(if (stacked) Modifier.fillMaxWidth() else Modifier.width(if (latencyOnly) 122.dp else 63.dp)) {
            if (trace.any { it != null })
                Spark(
                    listOf(trace),
                    listOf(colour),
                    if (stacked) 40 else 22,
                    maximum = scale.second,
                    baseline = scale.first,
                    cursor = cursor,
                    grid = false,
                    fill = true,
                    markers = cursor != null,
                )
            if (losses.any { it != null }) LossStrip(losses, colour, cursor, true)
        }
    }
    if (stacked) {
        Column(action, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Label(lineName, 15, p.text, medium, maxLines = 4)
            Trend()
            if (historical) Label("仅历史", 14, p.muted)
            else
                FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Label("延迟 " + latency, 14, latencyColour, medium)
                    if (!latencyOnly) Label("丢包率 " + lossText, 14, lossColour, semi)
                }
        }
    } else {
        Row(action, verticalAlignment = Alignment.CenterVertically) {
            Label(
                lineName,
                14,
                p.text,
                medium,
                Modifier.weight(1f).padding(end = 4.dp),
                maxLines = 2,
            )
            Trend()
            if (historical)
                Label("仅历史", 13, p.muted, modifier = Modifier.width(134.dp), align = TextAlign.End)
            else {
                Label(
                    latency,
                    if (latency.length > 8) 12 else 14,
                    latencyColour,
                    medium,
                    Modifier.width(75.dp),
                    align = TextAlign.End,
                )
                if (!latencyOnly) Label(lossText, 14, lossColour, semi, Modifier.width(59.dp), align = TextAlign.End)
            }
        }
    }
}
