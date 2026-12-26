package cc.pulsemonitor.pulse

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import java.text.NumberFormat
import java.util.Locale
import org.json.JSONArray

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun Manage(
    model: PulseModel,
    list: LazyListState,
    usage: Boolean,
    setUsage: (Boolean) -> Unit,
    settings: () -> Unit,
) {
    val session = model.state.str("session")
    val p = ink
    val cf = model.selected?.str("backend") == "cf"
    val fields = mapOf("session" to session)
    var query by remember(session) { mutableStateOf("") }
    var rows by remember(session) { mutableStateOf<List<RowData>?>(null) }
    var form by remember(session) { mutableStateOf<Pair<String, RowData>?>(null) }
    var deleting by remember(session) { mutableStateOf<RowData?>(null) }
    var sorting by remember(session) { mutableStateOf<List<RowData>?>(null) }
    var usageData by remember(session) { mutableStateOf<RowData?>(null) }
    var refresh by remember(session) { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(false) }
    var force by remember { mutableStateOf(false) }
    fun editNode(row: RowData) {
        if (model.selected?.str("backend") == "lite") {
            model.action("nodeConfiguration", fields + ("id" to row.str("id"))) { reply ->
                form = "saveNode" to reply.getJSONObject("configured")
            }
        } else form = "saveNode" to row
    }
    fun reload() {
        force = true
        refresh++
    }
    fun saved() {
        form = null
        deleting = null
        sorting = null
        refresh++
    }
    LaunchedEffect(session, usage, refresh) {
        if (!usage && rows != null && refresh == 0) return@LaunchedEffect
        loading = true
        try {
            val args = fields + ("force" to force.toString())
            force = false
            if (usage) model.perform("usage", args)?.let { usageData = it }
            else model.perform("manage", args)?.let { rows = it.rows("managed") }
        } finally {
            loading = false
        }
    }
    BackHandler(sorting != null) { if (!model.busy) sorting = null }
    Column(Modifier.fillMaxSize()) {
        Box(
            Modifier.fillMaxWidth()
                .padding(top = 5.dp)
                .heightIn(min = 68.dp)
                .padding(horizontal = 16.dp)
        ) {
            when {
                usage -> {
                    Box(Modifier.glass().align(Alignment.CenterStart)) {
                        PanelButton("back", "返回管理") { setUsage(false) }
                    }
                    Label("Cloudflare 用量", 17, p.text, semi, Modifier.align(Alignment.Center))
                }
                sorting != null -> {
                    Label(
                        "取消",
                        16,
                        p.accent,
                        modifier =
                            Modifier.align(Alignment.CenterStart)
                                .press(!model.busy) { sorting = null }
                                .padding(10.dp),
                    )
                    Label("服务器排序", 17, p.text, semi, Modifier.align(Alignment.Center))
                    Label(
                        "完成",
                        16,
                        p.accent,
                        semi,
                        Modifier.align(Alignment.CenterEnd)
                            .press(!model.busy) {
                                val ids = JSONArray(sorting.orEmpty().map { it.str("id") })
                                if (sorting == rows) sorting = null
                                else
                                    model.action("order", fields + ("order" to ids.toString())) {
                                        saved()
                                    }
                            }
                            .padding(10.dp),
                    )
                }
                else -> {
                    Column(Modifier.align(Alignment.CenterStart).fillMaxWidth(.6f)) {
                        Label("管理", if (cf) 22 else 30, p.text, bold)
                        if (cf) Label(model.state.str("title"), 12, p.muted)
                    }
                    Row(
                        Modifier.align(Alignment.CenterEnd).glass(),
                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        if (cf) PanelButton("user", "面板设置", p.accent, action = settings)
                        PanelButton("plus", "添加服务器", p.accent) {
                            form = "addNode" to RowData().put("group", if (cf) "Default" else "")
                        }
                    }
                }
            }
        }
        PullToRefreshBox(
            isRefreshing = loading && (if (usage) usageData != null else rows != null),
            onRefresh = { if (sorting == null && !model.busy && !loading) reload() },
            modifier = Modifier.fillMaxSize(),
        ) {
            val padding = PaddingValues(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 125.dp)
            if ((if (usage) usageData == null else rows == null)) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    if (loading) CircularProgressIndicator(color = p.accent)
                    else
                        Label(
                            "轻点重试",
                            16,
                            p.accent,
                            modifier = Modifier.press { reload() }.padding(16.dp),
                        )
                }
            } else if (usage) {
                Usage(usageData!!, list, padding)
            } else {
                val ordered = sorting
                val filtered =
                    remember(rows, ordered, query) {
                        ordered
                            ?: rows.orEmpty().filter {
                                query.isBlank() ||
                                    listOf(it.str("name"), it.str("region"), it.subtitle()).any { s
                                        ->
                                        s.contains(query.trim(), true)
                                    }
                            }
                    }
                LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = padding) {
                    if (ordered == null) {
                        if (cf)
                            item {
                                Column(
                                    Modifier.fillMaxWidth()
                                        .clip(capsule)
                                        .background(p.text.copy(.064f))
                                ) {
                                    Entry(query, "搜索服务器、地区或分组", "search") { query = it }
                                }
                                Spacer(Modifier.height(11.dp))
                            }
                        item {
                            Tile(radius = 25) {
                                MenuRow(
                                    if (cf) "站点设置" else "站点与访问权限",
                                    if (cf) "settings" else "globe",
                                ) {
                                    model.action("site", fields) { reply ->
                                        form = "saveSite" to reply.getJSONObject("site")
                                    }
                                }
                                if (cf) {
                                    Rule(58)
                                    MenuRow("Cloudflare 用量", "trend") { setUsage(true) }
                                }
                            }
                        }
                    }
                    item {
                        Row(
                            Modifier.fillMaxWidth()
                                .padding(top = 14.dp, start = 18.dp, end = 8.dp)
                                .heightIn(min = 45.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Label("服务器 ${filtered.size}", 16, p.muted, semi, Modifier.weight(1f))
                            if (cf && ordered == null && query.isBlank() && filtered.size > 1) {
                                Row(
                                    Modifier.press(!loading && !model.busy) { sorting = filtered }
                                        .padding(10.dp),
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Symbol("transfer", 18, p.accent)
                                    Label("排序", 16, p.accent)
                                }
                            }
                        }
                    }
                    if (filtered.isEmpty())
                        item {
                            Label(
                                if (query.isBlank()) "暂无服务器" else "没有匹配的服务器",
                                16,
                                p.muted,
                                modifier = Modifier.padding(18.dp),
                            )
                        }
                    itemsIndexed(filtered, key = { _, item -> item.str("id") }) { index, row ->
                        val first = if (index == 0) LocalLayout.current.radius.dp else 0.dp
                        val last =
                            if (index == filtered.lastIndex) LocalLayout.current.radius.dp else 0.dp
                        Column(
                            Modifier.animateItem()
                                .clip(RoundedCornerShape(first, first, last, last))
                                .background(p.card)
                        ) {
                            if (index > 0) Rule(if (cf) 55 else 20)
                            Row(
                                Modifier.fillMaxWidth()
                                    .heightIn(min = 77.dp)
                                    .press(ordered == null && row.flag("editable") && !loading) {
                                        editNode(row)
                                    }
                                    .padding(horizontal = 18.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                if (cf) {
                                    val online = row.flag("online")
                                    Symbol(
                                        if (online) "server" else "unavailable",
                                        22,
                                        if (online) p.ocean else p.muted,
                                        Modifier.semantics {
                                            contentDescription = if (online) "在线" else "离线"
                                        },
                                    )
                                }
                                Column(
                                    Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(3.dp),
                                ) {
                                    Label(row.str("name"), 17, p.text, semi)
                                    val subtitle =
                                        if (cf)
                                            listOf(row.str("group"), row.str("region"))
                                                .filter { it.isNotEmpty() }
                                                .joinToString(" · ")
                                        else row.subtitle()
                                    if (subtitle.isNotEmpty()) Label(subtitle, 14, p.muted)
                                }
                                if (ordered != null) {
                                    fun move(step: Int) {
                                        sorting =
                                            ordered.toMutableList().apply {
                                                add(index + step, removeAt(index))
                                            }
                                    }
                                    Row {
                                        if (index > 0)
                                            PanelButton("upSmall", "上移", p.accent) { move(-1) }
                                        else Spacer(Modifier.width(46.dp))
                                        if (index < ordered.lastIndex)
                                            PanelButton("downSmall", "下移", p.accent) { move(1) }
                                        else Spacer(Modifier.width(46.dp))
                                    }
                                } else {
                                    if (row.flag("hidden"))
                                        Symbol(
                                            "hidden",
                                            20,
                                            p.muted,
                                            Modifier.semantics { contentDescription = "已隐藏" },
                                        )
                                    if (!row.flag("editable")) Label("只读", 13, p.muted)
                                    else {
                                        var menu by remember { mutableStateOf(false) }
                                        Box {
                                            PanelButton("more", "管理" + row.str("name"), p.accent) {
                                                if (!model.busy && !loading) menu = true
                                            }
                                            DropdownMenu(
                                                menu,
                                                { menu = false },
                                                shape = RoundedCornerShape(20.dp),
                                                containerColor = p.card,
                                            ) {
                                                DropdownMenuItem(
                                                    text = { Label("编辑服务器", 16) },
                                                    onClick = {
                                                        menu = false
                                                        editNode(row)
                                                    },
                                                )
                                                if (!cf)
                                                    DropdownMenuItem(
                                                        text = { Label("探测任务", 16) },
                                                        onClick = {
                                                            menu = false
                                                            model.action(
                                                                "assignments",
                                                                fields + ("id" to row.str("id")),
                                                            ) { reply ->
                                                                form =
                                                                    "saveAssignments" to
                                                                        reply.getJSONObject(
                                                                            "assignments"
                                                                        )
                                                            }
                                                        },
                                                    )
                                                Rule()
                                                DropdownMenuItem(
                                                    text = { Label("删除服务器", 16, p.danger) },
                                                    onClick = {
                                                        menu = false
                                                        deleting = row
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    form?.let { (op, original) ->
        AdminEditor(model, op, original, rows.orEmpty(), close = { form = null }) { patch ->
            model.action(op, fields + patch) { saved() }
        }
    }
    deleting?.let { row ->
        DeleteServer(model, row, { deleting = null }) { code ->
            model.action(
                "deleteNode",
                fields +
                    mapOf(
                        "id" to row.str("id"),
                        "expectedName" to row.str("name"),
                        "code" to code,
                    ),
            ) {
                saved()
            }
        }
    }
}

@Composable
private fun Usage(data: RowData, list: LazyListState, padding: PaddingValues) {
    val p = ink
    val number = remember {
        NumberFormat.getNumberInstance(Locale.SIMPLIFIED_CHINESE).apply {
            maximumFractionDigits = 1
        }
    }
    LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = padding) {
        item {
            Label(
                "账号今日用量 · 免费方案参考",
                16,
                p.muted,
                semi,
                Modifier.padding(start = 18.dp, top = 6.dp, bottom = 10.dp),
            )
        }
        item {
            Tile(radius = 25) {
                data.rows("usage").forEachIndexed { index, row ->
                    val count = row.getDouble("today")
                    val limit = row.getDouble("limit")
                    val unit = row.str("unit")
                    val ratio = count / limit * 100
                    if (index > 0) Rule(19)
                    Column(
                        Modifier.padding(horizontal = 19.dp, vertical = 16.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Label(row.str("title"), 15, p.text, medium)
                        FlowRow(
                            Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            itemVerticalAlignment = Alignment.Bottom,
                        ) {
                            Label(
                                number.format(count) + unit,
                                22,
                                p.text,
                                bold,
                                Modifier.padding(end = 8.dp),
                            )
                            Label("共 " + number.format(limit) + unit, 16, p.muted)
                        }
                        Meter(ratio, 6)
                        FlowRow(
                            Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Label("已用 " + percent(ratio, 1), 13, p.muted)
                            row.num("yesterday")?.let {
                                Label("昨日 " + number.format(it) + unit, 13, p.muted)
                            }
                        }
                    }
                }
            }
        }
        item {
            Label(
                "整个 Cloudflare 账号的用量，按 UTC 自然日统计。更新于 " +
                    timeText(data.num("updated"), "HH:mm") +
                    "。",
                13,
                p.muted,
                modifier = Modifier.padding(horizontal = 18.dp, vertical = 11.dp),
                maxLines = 4,
            )
        }
    }
}
