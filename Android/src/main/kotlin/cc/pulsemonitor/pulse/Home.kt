package cc.pulsemonitor.pulse

import androidx.compose.animation.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.*
import androidx.compose.ui.unit.*

@Composable
internal fun Home(
    model: PulseModel,
    query: String,
    list: LazyListState,
    open: (RowData, Rect?) -> Unit,
    compare: (String, Int) -> Unit,
    lines: () -> Unit,
) {
    val p = ink
    val layout = LocalLayout.current
    val data = model.state
    val all = remember(data) { model.nodes }
    val rank by
        remember(data.str("session"), data.str("group"), all.map { it.str("id") }) {
            mutableStateOf(all.associate { it.str("id") to it.optInt("priority", 2) })
        }
    val rows =
        remember(data, query, rank) {
            all.filter { (it.str("name") + it.subtitle()).contains(query.trim(), true) }
                .sortedBy { if (it.flag("pinned")) -1 else rank[it.str("id")] ?: 2 }
        }
    val wideType = LocalDensity.current.fontScale > 1.18f
    val columns =
        if (
            layout.style.layout == "grid" &&
                LocalDensity.current.fontScale < 1.12f &&
                LocalWindowInfo.current.containerSize.width >=
                    with(LocalDensity.current) { 360.dp.roundToPx() }
        )
            2
        else 1
    val groups = remember(rows, columns) { rows.chunked(columns) }
    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        state = list,
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 3.dp, bottom = 126.dp),
    ) {
        if (data.has("problem") || data.has("partial")) {
            item("notice") {
                Label(
                    data.str("problem") + data.str("partial"),
                    14,
                    p.amber,
                    modifier = Modifier.padding(8.dp),
                    maxLines = 4,
                )
            }
        }
        if (query.isEmpty())
            for (block in layout.home) {
                if (block == "status")
                    item("status") {
                        val online = data.optInt("online")
                        val offline = all.size - online
                        val elevated = all.count { it.flag("online") && it.rising() }
                        val warning = all.count {
                            it.flag("online") && (it.flag("alert") || it.rising())
                        }
                        val beacon =
                            when {
                                offline > 0 -> p.danger
                                warning > 0 -> p.amber
                                else -> p.ocean
                            }
                        val banner = p.skin?.header?.takeUnless { wideType }
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 7.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            FlowRow(
                                Modifier.weight(1f),
                                maxItemsInEachRow = if (banner != null) 1 else Int.MAX_VALUE,
                                horizontalArrangement = Arrangement.SpaceBetween,
                                itemVerticalAlignment = Alignment.CenterVertically,
                            ) {
                                Row(
                                    Modifier.heightIn(min = 43.dp).padding(end = 7.dp).press {
                                        compare("resources", 0)
                                    },
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                                ) {
                                    Orb(beacon, online > 0)
                                    Label(
                                        if (offline == 0) "$online 台全部在线"
                                        else "$online/${all.size} 台在线",
                                        21,
                                        p.text,
                                        bold,
                                        Modifier.marked(1),
                                        maxLines = 2,
                                        lettering = 27,
                                    )
                                }
                                if (offline > 0 || warning > 0)
                                    Row(
                                        Modifier.heightIn(
                                            min = if (banner == null) 32.dp else 44.dp
                                        ),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                                    ) {
                                        if (offline > 0)
                                            Label(
                                                "$offline 台离线",
                                                14,
                                                p.danger,
                                                medium,
                                                Modifier.press { compare("resources", 1) },
                                            )
                                        if (data.optInt("alert") > 0)
                                            Label(
                                                "$warning 台需关注",
                                                14,
                                                p.amber,
                                                medium,
                                                Modifier.press { compare("resources", 2) },
                                            )
                                        else if (elevated > 0)
                                            Label(
                                                "$elevated 台延迟升高",
                                                14,
                                                p.amber,
                                                medium,
                                                Modifier.press { lines() },
                                            )
                                    }
                            }
                            if (banner != null)
                                ThemeIllustration(
                                    banner,
                                    Modifier.fillMaxWidth(.42f).widthIn(max = 158.dp),
                                )
                        }
                    }
                if (block == "totals" && (data.optInt("online") > 0 || data.has("monthly") || data.has("cumulative")))
                    item("totals") {
                        FlowRow(
                            Modifier.fillMaxWidth()
                                .padding(
                                    start = 7.dp,
                                    end = 7.dp,
                                    top = 6.dp,
                                    bottom = if (layout.compact) 9.dp else 13.dp,
                                ),
                            horizontalArrangement = Arrangement.spacedBy(9.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                            maxItemsInEachRow = if (wideType) 1 else 3,
                        ) {
                            listOf("down", "up", if (data.has("cumulative")) "cumulative" else "monthly").forEach { key ->
                                val flow = key == "down" || key == "up"
                                FlowRow(
                                    Modifier.weight(1f).press {
                                        compare(if (key == "monthly") "plans" else "network", 0)
                                    },
                                    maxItemsInEachRow = if (wideType) 2 else 1,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    itemVerticalAlignment = Alignment.CenterVertically,
                                    verticalArrangement = Arrangement.spacedBy(2.dp),
                                ) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                                    ) {
                                        if (flow)
                                            Symbol(
                                                if (key == "down") "in" else "out",
                                                17,
                                                if (key == "down") p.seriesBlue else p.indigo,
                                            )
                                        Label(
                                            directions[key]
                                                ?: if (key == "cumulative") {
                                                    if (data.flag("monthlyPartial")) "累计·部分" else "累计收发"
                                                } else if (data.flag("monthlyPartial")) "流量·部分"
                                                else data.str("monthlyTitle"),
                                            14,
                                            if (p.skin != null) p.text else p.muted,
                                            medium,
                                            lettering = 17,
                                        )
                                    }
                                    ValueLabel(
                                        data.num(key),
                                        speed = flow,
                                        base = if (flow) 1024 else data.optInt("base", 1024),
                                        size = if (wideType) 18 else 22,
                                        unit = 12,
                                        weight = bold,
                                    )
                                }
                            }
                        }
                    }
                if (block == "plans" && all.any { it.has("limit") || it.has("days") })
                    item("plans") {
                        HomePlan(data, all, wideType) { compare("plans", 0) }
                    }
            }
        item("heading") {
            Row(
                Modifier.fillMaxWidth()
                    .heightIn(min = if (layout.compact) 56.dp else 58.dp)
                    .padding(horizontal = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Label(
                    if (query.isBlank()) "服务器" else "找到 ${rows.size} 台",
                    19,
                    p.text,
                    bold,
                    Modifier.marked(),
                    lettering = 24,
                )
                if (data.optInt("outside") > 0) {
                    Spacer(Modifier.width(8.dp))
                    Label(
                        "组外 ${data.optInt("outside")} 台",
                        13,
                        p.amber,
                        semi,
                        Modifier.press { model.action("group") },
                    )
                }
                Spacer(Modifier.weight(1f))
                ScopeChooser(model)
            }
        }
        itemsIndexed(groups, key = { _, pair -> "server:" + pair.first().str("id") }) { row, pair ->
            val holder =
                Modifier.animateItem()
                    .padding(
                        bottom =
                            if (p.skin?.badge != null) 16.dp
                            else if (layout.compact) 6.dp else 10.dp
                    )
            if (columns == 1) {
                val server = pair.first()
                ServerTile(server, data.num("timestamp"), holder.openTile(server, open), row)
            } else {
                Row(
                    holder.height(IntrinsicSize.Min),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    val hasSubtitle = pair.any { it.subtitle().isNotEmpty() }
                    for ((column, server) in pair.withIndex()) key(server.str("id")) {
                        InstrumentTile(
                            server,
                            data.num("timestamp"),
                            true,
                            Modifier.weight(1f).fillMaxHeight().openTile(server, open),
                            reserveSubtitle = hasSubtitle,
                            sticker = row * 2 + column,
                        )
                    }
                    if (pair.size == 1) Spacer(Modifier.weight(1f))
                }
            }
        }
        if (rows.isEmpty())
            item("empty") {
                Label(
                    if (query.isNotBlank()) "没有匹配的服务器" else "暂无服务器",
                    17,
                    p.muted,
                    modifier = Modifier.fillMaxWidth().padding(26.dp),
                    align = TextAlign.Center,
                )
            }
    }
}

@Composable
private fun HomePlan(data: RowData, rows: List<RowData>, stacked: Boolean, show: () -> Unit) {
    val p = ink
    val nearest = rows.firstOrNull { it.str("id") == data.str("nearest") }
    val lowest = rows.firstOrNull { it.str("id") == data.str("lowest") }
    val limited = data.optInt("limited")
    val measured = data.optInt("measured")
    val over = data.optInt("over")
    val expired = data.optInt("expired")
    Tile(Modifier.padding(horizontal = 7.dp).press(action = show), radius = 20) {
        Box(
            Modifier.fillMaxWidth().padding(start = 15.dp, end = 12.dp, top = 11.dp, bottom = 7.dp)
        ) {
            FlowRow(
                Modifier.fillMaxWidth().padding(end = 14.dp),
                maxItemsInEachRow = if (stacked) 1 else Int.MAX_VALUE,
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (limited > 0)
                    Column(
                        Modifier.weight(1.15f),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Label(
                            "剩余流量",
                            14,
                            if (p.skin == null) p.muted else p.text,
                            modifier = Modifier.marked(1),
                            lettering = 17,
                        )
                        Label(
                            if (measured > 0) data.traffic("remaining") else "未知",
                            20,
                            p.text,
                            bold,
                        )
                        Label(quotaSummary(limited, measured), 13, p.muted)
                    }
                if (rows.any { it.has("days") }) {
                    if (limited > 0 && !stacked)
                        Box(
                            Modifier.padding(end = 16.dp)
                                .width(.6.dp)
                                .height(60.dp)
                                .background(p.stroke)
                        )
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Label(
                            "最近到期",
                            14,
                            if (p.skin == null) p.muted else p.text,
                            modifier = Modifier.marked(2),
                            lettering = 17,
                        )
                        Label(
                            nearest?.str("countdown") ?: "均已过期",
                            17,
                            nearest?.expiryInk(p)?.takeIf { it != p.muted } ?: p.text,
                            bold,
                        )
                        Label(nearest?.str("name") ?: "—", 13, p.muted)
                    }
                }
            }
            Symbol("chevron", 14, p.hint, Modifier.align(Alignment.TopEnd))
        }
        if (over > 0 || expired > 0)
            Column(Modifier.padding(horizontal = 15.dp)) {
                Rule()
                FlowRow(
                    Modifier.heightIn(min = 34.dp),
                    horizontalArrangement = Arrangement.spacedBy(18.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically),
                ) {
                    if (over > 0)
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Symbol("alert", 17, p.danger)
                            Spacer(Modifier.width(7.dp))
                            Label("$over 台流量超额", 14, p.danger, medium)
                        }
                    if (expired > 0)
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Symbol("calendar", 16, p.danger)
                            Spacer(Modifier.width(7.dp))
                            Label("$expired 台已过期", 14, p.danger, medium)
                        }
                }
            }
        else if (measured > 1 && lowest != null)
            Column(Modifier.padding(horizontal = 15.dp)) {
                Rule()
                Row(
                    Modifier.heightIn(min = 34.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Label("余量最少", 13, p.muted)
                    Label(lowest.str("name"), 13, p.text, medium, Modifier.weight(1f))
                    Label(lowest.traffic("remaining"), 13, lowest.balanceInk(p), semi)
                }
            }
    }
}

@Composable
internal fun StatusMark(server: RowData, size: Int = 16) {
    val p = ink
    when {
        !server.flag("online") -> Symbol("offline", size, p.danger)
        server.flag("alert") -> Symbol("alert", size, p.amber)
        server.rising() -> Symbol("alert", size, p.amber)
        else -> Symbol("dot", size, p.ocean)
    }
}

@Composable
internal fun ServerTile(
    server: RowData,
    now: Double?,
    modifier: Modifier = Modifier,
    sticker: Int = 0,
) {
    val style = LocalLayout.current.style
    if (
        style.gauge != "meter" ||
            style.metrics != resources.keys.toList() ||
            style.rows != listOf("speed", "plan")
    ) {
        InstrumentTile(server, now, false, modifier, sticker = sticker)
        return
    }
    val p = ink
    val larger = LocalDensity.current.fontScale > 1.12f
    Tile(modifier, 22, sticker = sticker) {
        Column(
            Modifier.fillMaxWidth()
                .padding(
                    horizontal = 16.dp,
                    vertical = if (LocalLayout.current.compact) 6.dp else 10.dp,
                )
        ) {
            val subtitle = server.subtitle()
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                StatusMark(server)
                Spacer(Modifier.width(7.dp))
                Label(server.str("name"), 17, p.text, semi, Modifier.weight(1f), maxLines = 2)
                if (server.flag("pinned")) Symbol("pinned", 16, p.accent)
                Spacer(Modifier.width(5.dp))
                if (!larger) Label(subtitle, 14, p.muted, modifier = Modifier.widthIn(max = 136.dp))
                Spacer(Modifier.width(7.dp))
                Symbol("chevron", 14, p.hint)
            }
            if (larger && subtitle.isNotEmpty())
                Label(
                    subtitle,
                    13,
                    p.muted,
                    modifier = Modifier.padding(start = 23.dp, top = 2.dp),
                    maxLines = 2,
                )
            Spacer(Modifier.height(8.dp))
            if (server.flag("online")) {
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(if (larger) 7.dp else 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    resources.forEach { (key, title) ->
                        Column(Modifier.weight(1f)) {
                            Label(title, 13, p.muted)
                            Label(percent(server.num(key)), if (larger) 15 else 17, p.text, semi)
                            Spacer(Modifier.height(4.dp))
                            Meter(server.num(key))
                        }
                    }
                    Box(Modifier.width(.7.dp).height(44.dp).background(p.stroke))
                    Column(
                        Modifier.width(if (larger) 116.dp else 109.dp),
                        verticalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        directions.keys.forEach { key ->
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Symbol(key, 15, if (key == "down") p.seriesBlue else p.indigo)
                                ValueLabel(
                                    server.num(key),
                                    size = if (larger) 14 else 15,
                                    unit = 11,
                                    weight = medium,
                                )
                            }
                        }
                    }
                }
            } else
                Row(Modifier.fillMaxWidth()) {
                    Label("离线", 14, p.danger, medium)
                    Spacer(Modifier.weight(1f))
                    Label(ageText(server.num("updated"), now), 14, p.muted)
                }
            if (server.has("limit") || server.has("days")) {
                Spacer(Modifier.height(8.dp))
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    if (server.has("limit")) {
                        Symbol("transfer", 14, p.muted)
                        Spacer(Modifier.width(5.dp))
                        Label(
                            server.balance(),
                            13,
                            server.balanceInk(p),
                            medium,
                            Modifier.weight(1f),
                        )
                    } else Spacer(Modifier.weight(1f))
                    if (server.has("days")) {
                        Symbol("calendar", 14, p.muted)
                        Spacer(Modifier.width(5.dp))
                        Label(server.str("countdown"), 13, server.expiryInk(p), medium)
                    }
                }
            }
        }
    }
}

@Composable
internal fun ScopeChooser(model: PulseModel) {
    val data = model.state
    val p = ink
    var groupMenu by remember { mutableStateOf(false) }
    val groups = data.labels("groups")
    if (groups.size > 1) {
        val full = if (data.flag("combined")) "全部来源" else "全部分组"
        BoxWithConstraints {
            val title = if (!data.has("group")) full else data.str("group").ifEmpty { "未分组" }
            val narrow = maxWidth < 46.dp + 56.dp * LocalDensity.current.fontScale
            Row(
                Modifier.press { groupMenu = true }
                    .glass()
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Label(
                    if (narrow && !data.has("group")) "全部" else title,
                    14,
                    p.text,
                    medium,
                    Modifier.widthIn(max = 135.dp).weight(1f, fill = false).clearAndSetSemantics {
                        contentDescription = title
                    },
                )
                Symbol("downSmall", 14)
            }
            Dropdown(
                groupMenu,
                { groupMenu = false },
                listOf(full) + groups.map { it.ifEmpty { "未分组" } },
                if (data.has("group")) 1 + groups.indexOf(data.str("group")) else 0,
            ) {
                model.action("group", if (it == 0) emptyMap() else mapOf("group" to groups[it - 1]))
            }
        }
    }
}

@Composable
private fun Modifier.openTile(
    server: RowData,
    open: (RowData, Rect?) -> Unit,
): Modifier {
    var position by remember { mutableStateOf<LayoutCoordinates?>(null) }
    return onPlaced { position = it }
        .press {
            open(server, position?.takeIf { it.isAttached }?.boundsInRoot())
        }
}
