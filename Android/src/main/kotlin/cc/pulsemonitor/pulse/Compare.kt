package cc.pulsemonitor.pulse

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import kotlin.math.*

internal val sections =
    linkedMapOf(
        "resources" to "资源",
        "plans" to "流量与到期",
        "network" to "实时网速",
        "regions" to "地区分布",
        "connections" to "连接与进程",
        "load" to "系统负载",
        "disk" to "磁盘吞吐",
        "operations" to "读写与等待",
        "system" to "处理器与交换空间",
        "monthly" to "本月收发",
        "transfer" to "累计收发",
    )
internal val metrics =
    mapOf(
        "resources" to resources,
        "network" to directions,
        "plans" to linkedMapOf("used" to "已用", "remaining" to "剩余", "days" to "到期"),
        "connections" to linkedMapOf("tcp_conn" to "TCP", "udp_conn" to "UDP", "processes" to "进程"),
        "load" to linkedMapOf("load0" to "1 分钟", "load1" to "5 分钟", "load2" to "15 分钟"),
        "disk" to linkedMapOf("readBytes" to "读取", "writeBytes" to "写入", "utilization" to "繁忙度"),
        "operations" to linkedMapOf("read" to "读/秒", "write" to "写/秒", "wait" to "等待"),
        "system" to linkedMapOf("cpu_cores" to "核心", "swap" to "交换", "uptime" to "运行"),
        "monthly" to linkedMapOf("net_rx_monthly" to "下载", "net_tx_monthly" to "上传"),
        "transfer" to linkedMapOf("net_rx" to "下载", "net_tx" to "上传"),
    )

private val lastKnown =
    setOf(
        "days",
        "used",
        "remaining",
        "net_rx",
        "net_tx",
        "net_rx_monthly",
        "net_tx_monthly",
        "cpu_cores",
    )

internal fun RowData.measure(key: String, now: Double?): Double? {
    if (key !in lastKnown && !flag("online")) return null
    return when (key) {
        "swap" ->
            num("swap_total")
                ?.takeIf { it > 0 }
                ?.let { total -> num("swap_used")?.times(100.0 / total) }
        "uptime" -> num("booted")?.let { now?.minus(it)?.coerceAtLeast(0.0) }
        else -> num(key)
    }
}

internal fun duration(value: Double?): String =
    when {
        value == null -> "—"
        value >= 86400 -> "${(value/86400).toInt()} 天"
        value >= 3600 -> "${(value/3600).toInt()} 小时"
        else -> "${(value/60).toInt()} 分钟"
    }

internal fun RowData.formatted(key: String, now: Double?): String {
    if (key == "days") return if (!flag("expiry")) "—" else str("countdown").ifEmpty { "未设到期日" }
    if (key == "remaining" && flag("traffic") && !has("limit")) return "未设限额"
    val value = measure(key, now) ?: return "—"
    return when (key) {
        "uptime" -> duration(value)
        "used",
        "remaining",
        "net_rx",
        "net_tx",
        "net_rx_monthly",
        "net_tx_monthly" -> traffic(key)
        "down",
        "up",
        "readBytes",
        "writeBytes" -> speed(value)
        "cpu",
        "memory",
        "disk",
        "swap",
        "utilization" -> percent(value)
        "wait" -> decimal(value) + " ms"
        "load0",
        "load1",
        "load2" -> decimal(value, 2)
        else -> decimal(value, 0)
    }
}

internal fun availableSections(nodes: List<RowData>, order: List<String>): List<String> =
    order.filter { section ->
        when (section) {
            "resources",
            "network" -> true
            "regions" -> nodes.any { it.str("region").isNotEmpty() }
            "plans" -> nodes.any { it.flag("traffic") || it.flag("expiry") }
            else ->
                nodes.any { row ->
                    metrics.getValue(section).keys.any { row.measure(it, 0.0) != null }
                }
        }
    }

@Composable
internal fun Segments(options: List<String>, index: Int, change: (Int) -> Unit) {
    val p = ink
    val position by animateFloatAsState(index.toFloat(), spring(.86f, 500f), label = "selection")
    BoxWithConstraints(
        Modifier.fillMaxWidth()
            .clip(capsule)
            .background(p.text.copy(if (p.dark) .14f else .065f))
            .padding(2.dp)
    ) {
        val unit = maxWidth / options.size
        Box(Modifier.matchParentSize()) {
            Box(
                Modifier.offset { IntOffset((unit * position).roundToPx(), 0) }
                    .width(unit)
                    .fillMaxHeight()
                    .shadow(1.dp, capsule)
                    .background(if (p.dark) Color(0xFF626267) else Color.White, capsule)
            )
        }
        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min)) {
            options.forEachIndexed { i, label ->
                Box(
                    Modifier.weight(1f)
                        .fillMaxHeight()
                        .heightIn(min = 28.dp)
                        .semantics { selected = i == index }
                        .press { change(i) },
                    contentAlignment = Alignment.Center,
                ) {
                    Label(
                        label,
                        13,
                        p.text,
                        if (i == index) semi else medium,
                        Modifier.padding(vertical = 5.dp),
                    )
                }
            }
        }
    }
}

@Composable
internal fun Compare(
    model: PulseModel,
    query: String,
    list: LazyListState,
    filter: Int,
    setFilter: (Int) -> Unit,
    target: String,
    clearTarget: () -> Unit,
    open: (RowData) -> Unit,
) {
    val data = model.state
    val p = ink
    val all = remember(data) { model.nodes }
    var sortBy by rememberSaveable { mutableStateOf("") }
    val scope = remember(all) { all.map { it.str("id") }.toSet() }
    // One order for every table. Fresh readings should not move a row under a finger.
    val ranks =
        remember(scope, sortBy) {
            all.sortedBy { it.sortRank(sortBy, data.num("timestamp")) }
                .mapIndexed { index, row -> row.str("id") to index }
                .toMap()
        }
    val nodes =
        remember(all, filter, query, ranks) {
            all.filter { node ->
                    (node.str("name") + node.subtitle()).contains(query.trim(), true) &&
                        when (filter) {
                            1 -> !node.flag("online")
                            2 -> node.flag("online") && (node.flag("alert") || node.rising())
                            3 -> node.flag("pinned")
                            else -> true
                        }
                }
                .sortedBy { ranks[it.str("id")] }
        }
    val keys = availableSections(all, LocalLayout.current.comparison + sections.keys.drop(3))
    val filters = listOf("全部", "离线", "需关注", "置顶")
    var extra by rememberSaveable { mutableStateOf(listOf<String>()) }
    fun toggle(section: String) {
        extra = if (section in extra) extra - section else extra + section
    }
    fun sort(key: String) {
        sortBy = if (key == sortBy || key == "name") "" else key
    }
    LaunchedEffect(target) {
        if (target.isNotEmpty()) {
            val i = keys.indexOf(target)
            if (target !in primarySections && target !in extra) toggle(target)
            if (target == "plans" && sortBy.isEmpty()) {
                if (nodes.any { it.has("days") }) sortBy = "days"
                else if (nodes.any { it.has("remaining") }) sortBy = "remaining"
            }
            if (nodes.isNotEmpty() && i >= 0) list.animateScrollToItem(if (i == 0) 0 else i + 1)
            else list.scrollToItem(0)
            clearTarget()
        }
    }
    val gap = if (LocalLayout.current.compact) 10.dp else 15.dp
    LazyColumn(
        Modifier.fillMaxSize(),
        state = list,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = gap, bottom = 124.dp),
        verticalArrangement = Arrangement.spacedBy(gap),
    ) {
        item("filter") {
            Box(Modifier.padding(bottom = 10.dp)) { Segments(filters, filter, setFilter) }
        }
        if (nodes.isEmpty())
            item {
                Label(
                    if (query.isNotEmpty()) "没有匹配的服务器" else "暂无${filters[filter]}服务器",
                    16,
                    p.muted,
                    modifier = Modifier.fillMaxWidth().padding(vertical = 45.dp),
                    align = TextAlign.Center,
                )
            }
        else
            items(keys, key = { it }) { section ->
                if (section == keys.firstOrNull { it !in primarySections }) {
                    Label(
                        "更多指标",
                        16,
                        p.muted,
                        semi,
                        Modifier.padding(start = 18.dp, top = 8.dp, bottom = 9.dp),
                    )
                }
                Matrix(
                    section,
                    data,
                    nodes,
                    nodes.size == all.size,
                    sortBy,
                    ::sort,
                    section in extra,
                    { toggle(section) },
                    open,
                )
            }
    }
}

private val primarySections = sections.keys.take(3).toSet()

private fun RowData.sortRank(key: String, now: Double?): Double {
    if (key.isEmpty()) return optInt("priority", 2).toDouble()
    val value = measure(key, now) ?: return Double.MAX_VALUE
    return when (key) {
        "days" -> if (value < 0) 1e9 - value else value
        "remaining" -> value
        else -> -value
    }
}

@Composable
private fun Matrix(
    section: String,
    data: RowData,
    nodes: List<RowData>,
    complete: Boolean,
    by: String,
    sort: (String) -> Unit,
    expanded: Boolean,
    toggle: () -> Unit,
    open: (RowData) -> Unit,
) {
    val p = ink
    val now = data.num("timestamp")
    val primary = section in primarySections
    val columns =
        metrics[section].orEmpty().filterKeys { key ->
            section != "plans" || nodes.any { it.flag(if (key == "days") "expiry" else "traffic") }
        }
    val count = nodes.count { it.has("limit") }
    val over = nodes.count { (it.num("percent") ?: 0.0) > 100.0 }
    val base = data.optInt("base", 1024)
    val title =
        when {
            section == "plans" && "days" !in columns -> "套餐流量"
            section == "plans" && "used" !in columns -> "到期时间"
            section == "monthly" && data.str("monthlyTitle").startsWith("本期") -> "本期收发"
            else -> sections.getValue(section)
        }
    val detail =
        when {
            section == "plans" && count > 0 ->
                quotaSummary(count, nodes.count { it.has("remaining") }) +
                    (if (over > 0) " · $over 台超额" else "")
            section == "network" -> {
                val cumulative = nodes.all { it.str("kind") == backends["nezha"] }
                val traffic = nodes.filter { it.str("kind") == backends["nezha"] || it.flag("traffic") }
                val totals = traffic.flatMap {
                    if (cumulative) listOfNotNull(it.num("net_rx"), it.num("net_tx"))
                    else listOfNotNull(it.num("net_rx_monthly"), it.num("net_tx_monthly"))
                }
                if (totals.isEmpty()) ""
                else
                    (if (cumulative) "累计" else data.str("monthlyTitle").take(2)) +
                        "收发" +
                        (if (totals.size == 2 * traffic.size) " " else "（部分）") +
                        bytes(totals.sum(), base)
            }
            expanded && (section == "monthly" || section == "transfer") ->
                columns.keys.zip(listOf("↓", "↑")).joinToString("  ") { (k, arrow) ->
                    val values = nodes.mapNotNull { it.num(k) }
                    arrow + " " + bytes(values.takeIf { it.isNotEmpty() }?.sum(), base)
                }
            else -> ""
        }
    Tile(radius = if (primary) 27 else 22) {
        Column(
            Modifier.padding(horizontal = 20.dp)
                .padding(
                    top = if (primary) 18.dp else 0.dp,
                    bottom = if (primary || expanded) 7.dp else 0.dp,
                )
        ) {
            Row(
                Modifier.fillMaxWidth()
                    .then(
                        if (primary) Modifier
                        else Modifier.heightIn(min = 54.dp).press(action = toggle)
                    ),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                FlowRow(
                    Modifier.weight(1f),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    itemVerticalAlignment = Alignment.CenterVertically,
                ) {
                    Row(
                        Modifier.padding(end = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        if (primary)
                            Symbol(
                                when (section) {
                                    "resources" -> "cpu"
                                    "plans" -> "calendar"
                                    else -> "transfer"
                                },
                                20,
                                p.accent,
                            )
                        Label(
                            title,
                            17,
                            p.text,
                            if (primary) semi else medium,
                            Modifier.marked(1),
                            lettering = 19,
                        )
                    }
                    if (detail.isNotEmpty()) Label(detail, 14, p.muted, maxLines = 2)
                }
                if (!primary) Symbol(if (expanded) "downSmall" else "chevron", 16, p.muted)
            }
            val snapshot = data.takeIf { complete }
            if (primary) {
                Spacer(Modifier.height(15.dp))
                when (section) {
                    "resources" -> ResourceTotals(nodes, snapshot, sort)
                    "plans" -> PlanTotals(nodes, snapshot)
                    "network" -> TransferTotals(nodes, snapshot, open)
                }
                Spacer(Modifier.height(16.dp))
            }
            androidx.compose.animation.AnimatedVisibility(visible = primary || expanded) {
                Column {
                    if (section == "regions") RegionRows(nodes)
                    else ComparisonRows(section, columns, nodes, now, by, sort, open)
                }
            }
        }
    }
}

@Composable
private fun RegionRows(nodes: List<RowData>) {
    val p = ink
    val regions =
        remember(nodes) {
            nodes
                .groupBy { it.str("region") }
                .entries
                .sortedWith(
                    compareByDescending<Map.Entry<String, List<RowData>>> { it.value.size }
                        .thenBy { it.key }
                )
        }
    regions.forEach { (code, rows) ->
        Rule()
        Column(
            Modifier.padding(vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            Row {
                Label(
                    rows.first().country() ?: code.ifEmpty { "未标注地区" },
                    15,
                    modifier = Modifier.weight(1f),
                )
                Label("${rows.count { it.flag("online") }}/${rows.size} 台在线", 14, p.muted)
            }
            Box(Modifier.fillMaxWidth().height(5.dp).background(p.stroke, capsule)) {
                Box(
                    Modifier.fillMaxWidth(rows.size.toFloat() / nodes.size)
                        .fillMaxHeight()
                        .background(p.accent, capsule)
                )
            }
        }
    }
}
