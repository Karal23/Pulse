package cc.pulsemonitor.pulse

import androidx.compose.animation.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlin.math.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal val detailSections =
    linkedMapOf("resources" to "资源与网速", "lines" to "线路", "plan" to "流量与到期", "machine" to "设备与系统")

@Composable
internal fun Detail(
    model: PulseModel,
    node: RowData,
    list: LazyListState,
    focus: LineFocus?,
    refresh: Int,
    back: () -> Unit,
) {
    val p = ink
    val id = node.str("id")
    val now = model.state.num("timestamp")
    val date = focus?.start
    val age = if (now != null && date != null) now - date else 0.0
    val periods =
        linkedMapOf(1 to "近 1 小时", 6 to "近 6 小时", 24 to "近 24 小时", 168 to "近 7 天").filterKeys {
            it < 168 || node.flag("week")
        }
    var hours by
        rememberSaveable(id) {
            mutableIntStateOf(if (age < 3500) 1 else if (age < 21000) 6 else 24)
        }
    var time by rememberSaveable(id, date) { mutableStateOf<Double?>(null) }
    var planExpanded by rememberSaveable(id) { mutableStateOf(false) }
    var selected by rememberSaveable(id, focus) { mutableStateOf(focus?.probe) }
    var showOrigin by rememberSaveable(id, focus) { mutableStateOf(focus?.start != null) }
    var frozen by remember { mutableStateOf<RowData?>(null) }
    fun live() {
        time = null
        frozen = null
        showOrigin = false
    }
    var history by remember(id) { mutableStateOf<RowData?>(null) }
    var reload by remember { mutableIntStateOf(0) }
    var lastRefresh by remember { mutableIntStateOf(refresh) }
    LaunchedEffect(refresh) {
        if (lastRefresh != refresh) {
            live()
            reload++
            lastRefresh = refresh
        }
    }
    var menu by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    val data = frozen ?: history
    val shown = data?.optInt("hours") ?: hours
    val dates = remember(data) { data?.series("dates") ?: emptyList() }
    val cursor =
        remember(dates, time) {
            time?.let { t -> dates.indices.minByOrNull { abs((dates[it] ?: 0.0) - t) } }
        }
    val feedback = androidx.compose.ui.platform.LocalHapticFeedback.current
    val inspect: (Int) -> Unit = { index ->
        val next = dates.getOrNull(index)
        if (time != next) {
            feedback.performHapticFeedback(
                androidx.compose.ui.hapticfeedback.HapticFeedbackType.TextHandleMove
            )
            frozen = data
            showOrigin = false
            time = next
        }
    }
    val scope = rememberCoroutineScope()
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(owner, hours, id, reload) {
        var force = reload > 0 && history?.optInt("hours") == hours || failed
        owner.lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                val request =
                    mutableMapOf(
                        "id" to id,
                        "hours" to hours.toString(),
                        "force" to force.toString(),
                    )
                if (showOrigin && focus?.start != null) {
                    request["probe"] = focus.probe
                    request["start"] = focus.start.toString()
                    request["duration"] = focus.duration.toString()
                }
                val response = model.perform("history", request)
                force = false
                val h = response?.optJSONObject("history")
                failed = h == null
                if (h == null) break
                history = h
                if (showOrigin && frozen == null) {
                    time = h.num("arrival")
                    frozen = h
                }
                val expires = (h.optDouble("expires") * 1000).toLong()
                delay((expires - System.currentTimeMillis()).coerceAtLeast(1000))
            }
        }
    }
    val online = node.flag("online")
    val resourceCursor = cursor.takeUnless { node.flag("latencyOnly") }
    val resourceDates = if (node.flag("latencyOnly")) emptyList() else dates
    val pins = node.flag("pinned")
    val warning = node.str("attention")
    val order =
        LocalLayout.current.detail.filter { key ->
            when (key) {
                "plan" ->
                    node.has("limit") ||
                        node.has("price") ||
                        node.has("days") ||
                        node.has("net_rx_monthly") ||
                        node.has("net_tx_monthly")
                "lines" ->
                    node.rows("lines").isNotEmpty() || !history?.rows("lines").isNullOrEmpty()
                else -> true
            }
        }
    var scrolled by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(focus, data != null) {
        if (focus != null && data != null && !scrolled && "lines" in order) {
            list.animateScrollToItem(order.indexOf("lines"))
            scrolled = true
        }
    }
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(top = 5.dp)
                .heightIn(min = 68.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.glass()) { PanelButton("back", "返回", size = 24, action = back) }
            Column(
                Modifier.weight(1f).padding(horizontal = 9.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Label(node.str("name"), 15, p.text, semi)
                if (node.subtitle().isNotEmpty()) Label(node.subtitle(), 11, p.muted)
            }
            Box(Modifier.glass()) {
                PanelButton(if (pins) "pinned" else "pin", if (pins) "取消置顶" else "置顶", p.accent) {
                    model.action("pin", mapOf("id" to id))
                }
            }
        }
        Row(
            Modifier.fillMaxWidth().padding(start = 23.dp, end = 20.dp).heightIn(min = 42.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            if (time != null) {
                Row(
                    Modifier.weight(1f).press { live() },
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Symbol("clock", 17, p.accent)
                    Label(
                        timeText(
                            cursor?.let { dates[it] } ?: time,
                            if (shown >= 24) "M/d HH:mm" else "HH:mm:ss",
                        ),
                        14,
                        p.accent,
                        semi,
                    )
                    Label("回到最新", 13, p.accent)
                }
            } else if (warning.isNotEmpty()) {
                Symbol("alert", 17, p.amber)
                // Keep the period control and the chart in place as warnings change.
                BoxWithConstraints(Modifier.weight(1f)) {
                    val measure = rememberTextMeasurer()
                    val style = TextStyle(fontSize = 15.sp, fontWeight = medium)
                    val fits =
                        measure.measure(warning, style, maxLines = 1).size.width <=
                            constraints.maxWidth
                    val count = 1 + warning.count { it == '，' }
                    Label(
                        if (fits) warning else "$count 项需关注",
                        15,
                        p.text,
                        medium,
                        Modifier.clearAndSetSemantics { contentDescription = warning },
                    )
                }
            } else {
                if (online) {
                    Box(
                        Modifier.size(15.dp).background(p.ocean, capsule),
                        contentAlignment = Alignment.Center,
                    ) {
                        Symbol("check", 11, Color.White)
                    }
                } else Symbol("offline", 17, p.danger)
                Label(if (online) "在线" else "离线", 15, p.text, semi)
                Label(
                    ageText(node.num("updated"), now),
                    14,
                    p.muted,
                    modifier = Modifier.weight(1f),
                )
            }
            Box {
                Row(
                    Modifier.glass()
                        .press { menu = true }
                        .padding(horizontal = 13.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Label(periods[shown] ?: "近 1 小时", 14, p.accent, medium)
                    Symbol("downSmall", 16, p.accent)
                }
                Dropdown(
                    menu,
                    { menu = false },
                    periods.values.toList(),
                    periods.keys.indexOf(shown),
                ) {
                    hours = periods.keys.elementAt(it)
                    live()
                    reload = 0
                }
            }
        }
        if (failed)
            Label(
                "未能载入历史，轻点重试",
                14,
                p.amber,
                modifier = Modifier.padding(horizontal = 22.dp).press { reload++ },
            )
        LazyColumn(
            Modifier.fillMaxSize(),
            state = list,
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 128.dp),
            verticalArrangement = Arrangement.spacedBy(13.dp),
        ) {
            items(order, key = { it }) { key ->
                when (key) {
                    "resources" ->
                        Summary(node, data, resourceDates, resourceCursor, inspect, "plan" in order) {
                            planExpanded = true
                            scope.launch { list.animateScrollToItem(order.indexOf("plan")) }
                        }
                    "lines" ->
                        ProbeCard(
                            node,
                            data,
                            dates,
                            cursor,
                            inspect,
                            selected,
                            focus?.takeIf { showOrigin && data != null },
                        ) {
                            showOrigin = false
                            selected = if (it == selected) null else it
                        }
                    "plan" -> Subscription(node, planExpanded) { planExpanded = !planExpanded }
                    "machine" ->
                        Column(verticalArrangement = Arrangement.spacedBy(13.dp)) {
                            ActivityReadings(node, data, resourceDates, resourceCursor, inspect)
                            Equipment(node, now)
                        }
                }
            }
        }
    }
}

@Composable
internal fun Mark(index: Int, color: Color) {
    Canvas(Modifier.size(10.dp)) {
        val r = size.minDimension * .44f
        when (index % 3) {
            0 -> drawCircle(color, r)
            1 ->
                rotate(45f) {
                    drawRect(color, Offset(r * .3f, r * .3f), Size(1.62f * r, 1.62f * r))
                }
            else -> drawRoundRect(color, Offset(1f, 1f), Size(2 * r, 2 * r), CornerRadius(3f))
        }
    }
}

@Composable
private fun Summary(
    node: RowData,
    data: RowData?,
    dates: List<Double?>,
    cursor: Int?,
    inspect: (Int) -> Unit,
    plan: Boolean,
    openPlan: () -> Unit,
) {
    val p = ink
    var expanded by rememberSaveable { mutableStateOf("") }
    val larger = LocalDensity.current.fontScale > 1.14f
    val series =
        remember(data) {
            (resources + directions).keys.associateWith { data?.series(it) ?: emptyList() }
        }
    fun toggle(key: String) {
        expanded = if (expanded == key) "" else key
    }
    fun value(key: String): Double? =
        if (cursor == null) node.num(key) else series.getValue(key).getOrNull(cursor)
    Tile(radius = 25) {
        Column(
            Modifier.padding(horizontal = 16.dp)
                .padding(top = 12.dp, bottom = if (plan) 0.dp else 14.dp)
        ) {
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                resources.entries.forEachIndexed { index, (key, title) ->
                    val amount = value(key)
                    val capacity = node.num(capacityKey(key))
                    val used =
                        if (cursor == null) node.num(if (key == "disk") "disk_used" else "ram_used")
                        else amount?.let { capacity?.times(it / 100) }
                    val available = data?.has(key + "Scale") == true && dates.size > 1
                    Column(
                        Modifier.weight(1f)
                            .background(
                                if (expanded == key) p.lines[index].copy(.08f)
                                else Color.Transparent,
                                RoundedCornerShape(10.dp),
                            )
                            .press(available) { toggle(key) },
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Mark(index, p.lines[index])
                            Label(title, 15, p.text, semi, Modifier.weight(1f), lettering = 17)
                            if (available)
                                Symbol(if (expanded == key) "upSmall" else "downSmall", 16, p.muted)
                        }
                        val gauge = LocalLayout.current.style.gauge
                        if (gauge == "ring" && !larger) {
                            Ring(
                                amount,
                                false,
                                Modifier.align(Alignment.CenterHorizontally),
                                digits = 1,
                            )
                        } else {
                            Label(percent(amount, 1), if (larger) 18 else 20, p.text, semi)
                            if (gauge != "value") Meter(amount, 5)
                        }
                        val total = capacityLabel(key, capacity)
                        val usedLabel = if (used == null) null else bytes(used * 1048576)
                        val text =
                            when {
                                key == "cpu" || usedLabel == null -> total
                                larger &&
                                    total.substringAfter(" ") == usedLabel.substringAfter(" ") ->
                                    usedLabel.substringBefore(" ") + " / " + total
                                else -> "$usedLabel / $total"
                            }
                        Label(
                            text,
                            if (larger) 11 else 12,
                            p.muted,
                            maxLines = if (larger) 2 else 1,
                        )
                    }
                }
            }
            Spacer(Modifier.height(7.dp))
            val traces = resources.keys.map { series.getValue(it) }
            val high =
                max(100.0, traces.maxOfOrNull { it.filterNotNull().maxOrNull() ?: 0.0 } ?: 100.0)
            if (dates.size > 1)
                Spark(traces, p.lines, 57, high, 0.0, cursor, select = inspect, timestamps = dates)
            AnimatedVisibility(expanded in resources) {
                val slot = resources.keys.indexOf(expanded)
                if (slot >= 0) ReadingGraph(data, expanded, dates, cursor, inspect, p.lines[slot])
            }
            Spacer(Modifier.height(9.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(13.dp)) {
                directions.keys.forEachIndexed { i, key ->
                    val available = data?.has(key + "Scale") == true && dates.size > 1
                    Row(
                        Modifier.weight(1f).heightIn(min = 30.dp).press(available) { toggle(key) },
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        Symbol(
                            if (i == 0) "in" else "out",
                            18,
                            if (i == 0) p.seriesBlue else p.indigo,
                        )
                        Label(
                            speed(value(key)),
                            if (larger) 15 else 17,
                            p.text,
                            semi,
                            Modifier.weight(1f),
                            maxLines = 2,
                        )
                        if (available)
                            Symbol(if (expanded == key) "upSmall" else "downSmall", 16, p.muted)
                    }
                }
            }
            Spacer(Modifier.height(7.dp))
            if (dates.size > 1)
                Spark(
                    directions.keys.map { series.getValue(it) },
                    listOf(p.seriesBlue, p.indigo),
                    51,
                    maximum = maxOf(data?.num("upPeak") ?: 0.0, data?.num("downPeak") ?: 0.0, 1.0),
                    baseline = 0.0,
                    cursor = cursor,
                    markers = cursor != null,
                    mirrored = true,
                    select = inspect,
                    timestamps = dates,
                )
            AnimatedVisibility(expanded in directions) {
                Column {
                    for (key in directions.keys) ReadingGraph(
                        data,
                        key,
                        dates,
                        cursor,
                        inspect,
                        if (key == "down") p.seriesBlue else p.indigo,
                    )
                }
            }
            if (plan) {
                Rule()
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 45.dp).press(action = openPlan),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Label(
                        if (node.flag("traffic")) node.balance() else "套餐",
                        15,
                        node.balanceInk(p),
                        medium,
                        Modifier.weight(1f),
                    )
                    Label(node.str("countdown"), 15, node.expiryInk(p))
                    Symbol("chevron", 15, p.hint)
                }
            }
        }
    }
}

@Composable
internal fun TimeAxis(dates: List<Double?>) {
    val start = dates.firstOrNull() ?: return
    val end = dates.lastOrNull() ?: return
    Row(
        Modifier.fillMaxWidth().padding(top = 3.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        for (time in listOf(start, (start + end) / 2, end)) Label(
            timeText(time, if (end - start > 86000) "M/d HH:mm" else "HH:mm"),
            11,
            ink.muted,
        )
    }
}

@Composable
private fun ProbeCard(
    node: RowData,
    data: RowData?,
    dates: List<Double?>,
    cursor: Int?,
    inspect: (Int) -> Unit,
    selected: String?,
    origin: LineFocus?,
    choose: (String) -> Unit,
) {
    val p = ink
    val live = remember(node) { node.rows("lines").associateBy { it.str("probe") } }
    val lines =
        remember(data, live) {
            data?.rows("lines")?.takeIf { it.isNotEmpty() } ?: live.values.toList()
        }
    val active = lines.indexOfFirst { it.str("probe") == selected }.takeIf { it >= 0 }
    val stacked = LocalDensity.current.fontScale > 1.18f
    val showLoss = !node.flag("latencyOnly")
    val lossHeading = if (node.str("kind") == "极简探针" && cursor == null) "区间丢包率" else "丢包率"
    val low = data?.num("latencyMin")
    val high = data?.num("latencyMax")
    val traces = remember(data, lines) { lines.map { it.series("ping") } }
    val losses = remember(data, lines) { lines.map { it.series("loss") } }
    Tile(radius = 25) {
        Column(Modifier.padding(horizontal = 16.dp).padding(top = 10.dp, bottom = 11.dp)) {
            if (origin != null) {
                Column(
                    Modifier.padding(vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Label("概览采样 · " + origin.range, 13, p.muted)
                    val delay = latencyText(origin.latency, origin.loss)
                    Label("延迟 " + delay + if (showLoss) " · 丢包 " + percent(origin.loss, 1) else "", 15, p.text, medium)
                    Label(
                        if (cursor != null) "单机历史 · " + timeText(dates[cursor])
                        else "该时段没有单机历史，以下为最新读数。",
                        13,
                        p.muted,
                        maxLines = 2,
                    )
                }
                Rule()
            }
            Row(Modifier.heightIn(min = 29.dp), verticalAlignment = Alignment.CenterVertically) {
                Label("线路", 17, p.text, semi, Modifier.marked(3), lettering = 20)
                if (low != null && high != null)
                    Label("  ${decimal(low)}–${decimal(high)} ms", 12, p.muted)
                Spacer(Modifier.weight(1f))
                if (!stacked) {
                    Label(
                        "延迟",
                        13,
                        p.muted,
                        modifier = Modifier.width(78.dp),
                        align = TextAlign.End,
                    )
                    if (showLoss) Label(
                        lossHeading,
                        if (lossHeading.length > 3) 12 else 13,
                        p.muted,
                        modifier = Modifier.width(70.dp),
                        align = TextAlign.End,
                    )
                }
            }
            lines.forEachIndexed { index, line ->
                val key = line.str("probe")
                val color = p.lines[index % p.lines.size]
                // Resolve both values from one sample. A failed probe has no delay.
                val current = live[key]?.takeIf { cursor == null && it.flag("active") }
                val position = cursor ?: traces[index].lastIndex
                val ping =
                    if (current != null) current.num("ping") else traces[index].getOrNull(position)
                val loss =
                    if (current != null) current.num("loss") else losses[index].getOrNull(position)
                val full = (loss ?: 0.0) >= 100
                val raised = current?.flag("elevated") == true
                val delay = latencyText(ping, loss, raised)
                val latencyInk =
                    when {
                        full -> p.danger
                        raised -> p.amber
                        else -> p.text
                    }
                val lossInk =
                    when {
                        full -> p.danger
                        (loss ?: 0.0) > 0 -> p.amber
                        else -> p.muted
                    }
                Rule()
                Column(
                    Modifier.fillMaxWidth()
                        .heightIn(min = 44.dp)
                        .press { choose(key) }
                        .padding(vertical = if (stacked) 9.dp else 2.dp),
                    verticalArrangement = Arrangement.Center,
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Mark(index, color)
                        Label(
                            line.str("label"),
                            15,
                            if (active == index) color else p.text,
                            medium,
                            Modifier.weight(1f).padding(start = 7.dp),
                            maxLines = if (stacked) 4 else 2,
                        )
                        if (!stacked) {
                            Label(
                                delay,
                                if (delay.length > 8) 12 else 15,
                                latencyInk,
                                medium,
                                Modifier.width(78.dp),
                                align = TextAlign.End,
                            )
                            if (showLoss) Label(
                                percent(loss, 1),
                                15,
                                lossInk,
                                medium,
                                Modifier.width(70.dp),
                                align = TextAlign.End,
                            )
                        }
                    }
                    if (stacked) {
                        FlowRow(
                            Modifier.fillMaxWidth().padding(start = 17.dp, top = 5.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Label("延迟 " + delay, 14, latencyInk, medium)
                            if (showLoss) Label(lossHeading + " " + percent(loss, 1), 14, lossInk, medium)
                        }
                    }
                }
            }
            val selectedLine = active?.let { lines[it] }
            AnimatedVisibility(selectedLine?.has("mean") == true) {
                val line = selectedLine ?: return@AnimatedVisibility
                Label(
                    if (line.has("p95")) "延迟中位数 ${decimal(line.num("median"))} ms    P95 ${decimal(line.num("p95"))} ms"
                    else "平均延迟 ${decimal(line.num("mean"))} ms    峰值 ${decimal(line.num("peak"))} ms",
                    13,
                    p.muted,
                    modifier = Modifier.padding(vertical = 7.dp),
                    maxLines = 2,
                )
            }
            if (dates.size > 1) {
                Spark(
                    traces,
                    p.lines,
                    if (active == null) 80 else 124,
                    high,
                    low,
                    cursor,
                    selected = active,
                    select = inspect,
                    timestamps = dates,
                )
                if (showLoss) Column(Modifier.fillMaxWidth().scrub(dates.size, inspect, dates)) {
                    losses.forEachIndexed { i, values ->
                        LossStrip(values, p.lines[i % p.lines.size], cursor)
                    }
                }
                TimeAxis(dates)
            }
        }
    }
}

@Composable
private fun Equipment(node: RowData, now: Double?) {
    val p = ink
    val groups =
        remember(node, now) {
            val entries = mutableListOf<Pair<String, List<Pair<String, String?>>>>()
            fun fields(name: String, content: MutableList<Pair<String, String?>>.() -> Unit) {
                val list = buildList(content).filterNot { it.second.isNullOrBlank() }
                if (list.isNotEmpty()) entries.add(name to list)
            }
            fields("设备") {
                add("处理器" to node.str("processor"))
                add("架构" to node.str("arch"))
                add("物理核心" to node.str("physical"))
                add("逻辑核心" to node.str("cpu_cores"))
                add("虚拟化" to node.str("virtualization"))
                for ((key, title) in mapOf("ram" to "内存", "disk" to "磁盘", "swap" to "交换空间")) {
                    val total = node.num(key + "_total") ?: continue
                    val used = node.num(key + "_used")?.let { bytes(it * 1048576) + " / " } ?: ""
                    if (total > 0) add(title to (used + bytes(total * 1048576)))
                }
            }
            fields("传感器温度") {
                node.rows("sensors").forEach { item ->
                    add(item.str("name") to decimal(item.num("temperature")) + " ℃")
                }
            }
            fields("图形处理器") {
                node.labels("graphics").forEach { add("显卡" to it) }
                node.rows("devices").forEach { item ->
                    add("型号" to item.str("name"))
                    if (item.has("utilization")) add("使用率" to percent(item.num("utilization")))
                    if (item.has("memory")) add("显存" to percent(item.num("memory")))
                    if (item.has("temperature"))
                        add("温度" to decimal(item.num("temperature")) + " ℃")
                }
            }
            fields("系统") {
                add("发行版" to node.str("os"))
                add("内核" to node.str("kernel"))
                if (node.has("booted")) {
                    add("启动时间" to timeText(node.num("booted"), "yyyy/M/d HH:mm"))
                    add("持续运行" to node.formatted("uptime", now))
                }
                add("标签" to node.str("tag"))
                add("备注" to node.str("note"))
            }
            fields("累计收发") {
                for ((key, title) in metrics.getValue("transfer")) {
                    if (node.has(key)) add(title to node.formatted(key, now))
                }
                if (node.has("todayReceived")) add("今日下载" to node.traffic("todayReceived"))
                if (node.has("todaySent")) add("今日上传" to node.traffic("todaySent"))
            }
            fields("网络与探针") {
                add("网卡" to node.str("nic"))
                for (label in listOf("IPv4", "IPv6")) if (node.has(label.lowercase())) {
                    add(label to if (node.flag(label.lowercase())) "可用" else "不可用")
                }
                add("探针" to node.str("kind"))
                add("版本" to node.str("agent"))
                add("连接方式" to node.str("connection"))
                add("延迟探测" to node.str("probeMode"))
                for ((key, title) in
                    mapOf(
                        "sampleInterval" to "采集间隔",
                        "reportInterval" to "上报间隔",
                        "socketInterval" to "推送间隔",
                    )) {
                    if (node.has(key)) add(title to "${decimal(node.num(key))} 秒")
                }
                if (node.has("updated"))
                    add("最后上报" to timeText(node.num("updated"), "M/d HH:mm:ss"))
            }
            entries
        }
    Column(verticalArrangement = Arrangement.spacedBy(13.dp)) {
        groups.forEach { (name, rows) ->
            Tile(radius = 25) {
                Column(Modifier.padding(horizontal = 16.dp).padding(top = 17.dp, bottom = 6.dp)) {
                    Row(
                        Modifier.padding(bottom = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        Symbol(
                            if (name == "设备") "cpu" else if (name == "系统") "panels" else "lines",
                            19,
                            p.accent,
                        )
                        Label(name, 17, p.text, semi, Modifier.marked(), lettering = 19)
                    }
                    Fields(rows)
                }
            }
        }
    }
}

@Composable
internal fun Fields(pairs: List<Pair<String, String?>>) {
    for ((label, value) in pairs) {
        if (value.isNullOrBlank()) continue
        Rule()
        Row(
            Modifier.fillMaxWidth().heightIn(min = 44.dp).padding(vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Label(label, 15, ink.muted)
            Label(
                value,
                15,
                ink.text,
                medium,
                Modifier.weight(1f),
                maxLines = 8,
                align = TextAlign.End,
            )
        }
    }
}
