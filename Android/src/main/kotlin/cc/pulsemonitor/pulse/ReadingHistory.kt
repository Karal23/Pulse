package cc.pulsemonitor.pulse

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import kotlin.math.*

private val extraLabels =
    mapOf(
        "load0" to "1 分钟负载",
        "load1" to "5 分钟负载",
        "load2" to "15 分钟负载",
        "tcp_conn" to "TCP 连接",
        "udp_conn" to "UDP 连接",
        "processes" to "进程",
        "swap" to "交换空间",
        "readBytes" to "读取速度",
        "writeBytes" to "写入速度",
        "read" to "读取次数",
        "write" to "写入次数",
        "wait" to "磁盘等待",
        "utilization" to "磁盘繁忙度",
    )

private val activitySections =
    linkedMapOf(
        "负载与进程" to
            listOf(
                listOf("load0", "load1", "load2"),
                listOf("processes", "tcp_conn", "udp_conn"),
                listOf("swap"),
            ),
        "磁盘读写" to
            listOf(
                listOf("readBytes", "writeBytes"),
                listOf("read", "write"),
                listOf("wait", "utilization"),
            ),
    )

private fun formattedReading(key: String, value: Double?): String {
    if (value == null) return "—"
    return when (key) {
        in resources,
        "swap",
        "utilization" -> percent(value, 1)
        in directions,
        "readBytes",
        "writeBytes" -> speed(value)
        "read",
        "write" -> decimal(value) + " 次/秒"
        "load0",
        "load1",
        "load2" -> decimal(value, 2)
        "wait" -> decimal(value, 2) + " ms"
        else -> decimal(value, 0)
    }
}

@Composable
internal fun ActivityReadings(
    node: RowData,
    data: RowData?,
    dates: List<Double?>,
    cursor: Int?,
    inspect: (Int) -> Unit,
) {
    val p = ink
    var expanded by rememberSaveable { mutableStateOf("") }
    val series = remember(data) { extraLabels.keys.associateWith { data?.series(it).orEmpty() } }
    val stacked = LocalDensity.current.fontScale > 1.17f
    for ((label, groups) in activitySections) {
        val rows =
            groups
                .map { group -> group.filter { node.has(it) || data?.has(it) == true } }
                .filter { it.isNotEmpty() }
        if (rows.isEmpty()) continue
        Tile(radius = 25) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(9.dp),
                ) {
                    Symbol(if (label == "负载与进程") "cpu" else "server", 19, p.accent)
                    Label(label, 17, p.text, semi)
                }
                for (group in rows) {
                    Rule()
                    FlowRow(
                        Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                        verticalArrangement = Arrangement.spacedBy(7.dp),
                        maxItemsInEachRow = if (stacked) 1 else group.size,
                    ) {
                        for (key in group) {
                            val samples = series.getValue(key)
                            val available = samples.size >= 2 && data?.has(key + "Scale") == true
                            val number =
                                if (cursor == null) node.num(key) ?: samples.lastOrNull()
                                else samples.getOrNull(cursor)
                            Column(
                                Modifier.weight(1f)
                                    .heightIn(min = 45.dp)
                                    .semantics { selected = expanded == key }
                                    .background(
                                        if (expanded == key) p.accent.copy(.08f)
                                        else Color.Transparent,
                                        RoundedCornerShape(10.dp),
                                    )
                                    .press(available) {
                                        expanded = if (expanded == key) "" else key
                                    },
                                verticalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Label(
                                        extraLabels.getValue(key),
                                        13,
                                        p.muted,
                                        modifier = Modifier.weight(1f),
                                        maxLines = 2,
                                    )
                                    if (available)
                                        Symbol(
                                            if (expanded == key) "upSmall" else "downSmall",
                                            14,
                                            p.muted,
                                        )
                                }
                                FlowRow(
                                    horizontalArrangement = Arrangement.spacedBy(9.dp),
                                    itemVerticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Label(
                                        formattedReading(key, number),
                                        17,
                                        p.text,
                                        semi,
                                        maxLines = 2,
                                    )
                                    if (key == "swap" && node.has("swap_total")) {
                                        val total = node.getDouble("swap_total") * 1048576
                                        val used = number?.let { total * it / 100 }
                                        Label(bytes(used) + " / " + bytes(total), 13, p.muted)
                                    }
                                }
                                if (key == "swap") Meter(number)
                            }
                        }
                    }
                    AnimatedVisibility(expanded in group) {
                        if (expanded in group)
                            ReadingGraph(data, expanded, dates, cursor, inspect, p.accent)
                    }
                }
            }
        }
    }
}

@Composable
internal fun ReadingGraph(
    data: RowData?,
    key: String,
    dates: List<Double?>,
    cursor: Int?,
    inspect: (Int) -> Unit,
    tint: Color,
) {
    val p = ink
    val scale = data?.num(key + "Scale") ?: return
    val points = remember(data, key) { data.series(key) }
    if (points.size < 2) return
    val title = resources[key] ?: directions[key] ?: extraLabels[key] ?: return
    val divisor = data.num(key + "Divisor") ?: 1.0
    val peakAt = data.num(key + "PeakAt")
    val unit = data.str(key + "Unit").trimEnd()
    val peak = data.num(key + "Peak")
    val avg = data.num(key + "Mean")
    val value =
        formattedReading(key, if (cursor == null) points.lastOrNull() else points.getOrNull(cursor))
    val size = if (LocalDensity.current.fontScale > 1.2f) 172 else 148
    Column(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 10.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Label(title, 15, tint, medium, Modifier.weight(1f))
            Label(value, 16, p.text, semi)
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Column(
                Modifier.weight(1f).semantics {
                    contentDescription = title + "历史"
                    stateDescription = value
                    progressBarRangeInfo =
                        ProgressBarRangeInfo(
                            (cursor ?: points.lastIndex).toFloat(),
                            0f..points.lastIndex.toFloat(),
                            max(0, points.size - 2),
                        )
                    setProgress { n ->
                        inspect(n.roundToInt().coerceIn(points.indices))
                        true
                    }
                }
            ) {
                Spark(
                    listOf(points),
                    listOf(tint),
                    size,
                    scale,
                    0.0,
                    cursor,
                    fill = true,
                    select = inspect,
                    timestamps = dates,
                )
                TimeAxis(dates)
            }
            Column(Modifier.height(size.dp), verticalArrangement = Arrangement.SpaceBetween) {
                for (i in 4 downTo 0) Label(
                    decimal(scale * i / (4 * divisor), 2) + unit,
                    10,
                    p.muted,
                )
            }
        }
        FlowRow(
            Modifier.fillMaxWidth().padding(top = 9.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
            itemVerticalAlignment = Alignment.CenterVertically,
        ) {
            Label(
                "平均 " + formattedReading(key, avg),
                13,
                p.muted,
                modifier = Modifier.padding(end = 6.dp),
            )
            if (peakAt != null && peak != null) {
                Row(
                    Modifier.press {
                            dates.indices
                                .minByOrNull { abs((dates[it] ?: 0.0) - peakAt) }
                                ?.let(inspect)
                        }
                        .padding(vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Symbol("target", 15, tint)
                    Label(
                        "峰值 " +
                            formattedReading(key, peak) +
                            "  " +
                            timeText(
                                peakAt,
                                if (data.optInt("hours") >= 24) "M/d HH:mm" else "HH:mm:ss",
                            ),
                        13,
                        tint,
                        medium,
                        maxLines = 2,
                    )
                }
            }
        }
    }
}
