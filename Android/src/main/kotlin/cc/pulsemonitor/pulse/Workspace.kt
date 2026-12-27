package cc.pulsemonitor.pulse

import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.layer.*
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.*
import androidx.compose.ui.unit.*
import kotlin.math.*
import kotlinx.coroutines.launch

internal data class NodeRoute(
    val id: String,
    val focus: LineFocus? = null,
    val origin: Rect? = null,
)

private val tabNames = listOf("总览", "对比", "线路", "管理")

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun Workspace(model: PulseModel) {
    val data = model.state
    val session = data.str("session")
    val p = ink
    val scope = rememberCoroutineScope()
    val count = if (data.flag("manager")) 4 else 3
    var menu by remember { mutableStateOf("") }
    var modal by remember { mutableStateOf("") }
    var tab by rememberSaveable(session) { mutableIntStateOf(0) }
    var search by remember(session, tab) { mutableStateOf(false) }
    val searchField = remember { FocusRequester() }
    val focusManager = LocalFocusManager.current
    var query by remember(session, tab) { mutableStateOf("") }
    var filter by rememberSaveable(session) { mutableIntStateOf(0) }
    var target by remember(session) { mutableStateOf("") }
    var refresh by remember { mutableStateOf(false) }
    val group = data.str("group").takeIf { data.has("group") }
    var sample by model.lineSelection
    var reload by remember { mutableIntStateOf(0) }
    val routes = model.nodeRoutes
    val current = routes[tab]
    val node =
        remember(data, current) {
            current?.let { route -> model.nodes.firstOrNull { it.str("id") == route.id } }
        }
    val lists =
        listOf(
            rememberLazyListState(),
            rememberLazyListState(),
            rememberLazyListState(),
            rememberLazyListState(),
        )
    val detailLists = List(4) { rememberLazyListState() }
    val pageState = rememberSaveableStateHolder()
    val content = rememberGraphicsLayer()
    fun closeRoute(index: Int) {
        val previous = routes.remove(index) ?: return
        pageState.removeState("$session:$index:${previous.id}")
    }
    var usage by rememberSaveable(session) { mutableStateOf(false) }
    val usageList = rememberLazyListState()
    val selectedList =
        when {
            tab == 3 && usage -> usageList
            node == null -> lists[tab]
            else -> detailLists[tab]
        }
    val canNavigate = data.has("servers")
    val density = LocalDensity.current
    val dock = remember(tab, selectedList, density) { DockScroll(selectedList, density) }
    val totals = data.optJSONArray("servers")?.length() ?: 0
    LaunchedEffect(group) {
        query = ""
        search = false
    }
    LaunchedEffect(count) { if (tab >= count) tab = 0 }
    // Request focus only when opening search. The list is composed again
    // when returning from a server, including during a back gesture.
    LaunchedEffect(search) { if (search) searchField.requestFocus() }
    LaunchedEffect(current, node == null) { if (current != null && node == null) closeRoute(tab) }
    when (modal) {
        "new",
        "edit",
        "login" -> {
            Connect(
                model,
                if (modal == "new") null else model.selected,
                leave = {
                    modal = ""
                    model.issue = ""
                },
                initialLogin = modal == "login",
            )
            return
        }
        "themes" -> {
            ThemePage(model) { modal = "" }
            return
        }
    }
    val motion = remember(tab) { NodeMotion(node != null) }
    val index = tab
    fun open(server: RowData, focus: LineFocus? = null, origin: Rect? = null) {
        if (routes[index] != null) return
        if (search) focusManager.clearFocus()
        routes[index] = NodeRoute(server.str("id"), focus, origin)
        detailLists[index].requestScrollToItem(0)
    }
    val pop = {
        if (routes[index] === current) closeRoute(index)
    }
    fun back() {
        scope.launch { motion.dismiss(pop) }
    }
    fun refreshScreen() {
        if (model.busy) return
        refresh = true
        if (tab == 2 && node == null) sample = null
        model.action("refresh") { if (node != null || index == 2) reload++ }
    }
    LaunchedEffect(model.busy) { if (!model.busy) refresh = false }
    fun select(i: Int) {
        if (tab == i) {
            if (node != null) back()
            else if (i == 3 && usage) usage = false
            else scope.launch { lists[i].animateScrollToItem(0) }
        } else tab = i
    }
    fun compare(section: String, index: Int) {
        closeRoute(1)
        filter = index
        target = section
        tab = 1
    }
    BackHandler(enabled = current == null && (search || tab != 0)) {
        when {
            tab == 3 && usage -> usage = false
            search -> {
                search = false
                query = ""
            }
            else -> tab = 0
        }
    }
    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier.fillMaxSize().nestedScroll(dock).drawWithContent {
                content.record { this@drawWithContent.drawContent() }
                drawLayer(content)
            }
        ) {
            val entry = remember(tab) { Animatable(.0f) }
            LaunchedEffect(tab) { entry.animateTo(1f, tween(210, easing = FastOutSlowInEasing)) }
            Box(
                Modifier.fillMaxSize().graphicsLayer {
                    alpha = .66f + entry.value * .34f
                    scaleX = .985f + entry.value * .015f
                    scaleY = scaleX
                }
            ) {
                NodeStack(
                    motion,
                    node != null,
                    current?.origin,
                    pop,
                    collection = {
                        if (tab == 0 || p.skin != null) PageBackground(false)
                        Column(Modifier.fillMaxSize().statusBarsPadding().imePadding()) {
                            if (tab != 3) {
                                Box(
                                    Modifier.fillMaxWidth()
                                        .padding(top = 5.dp)
                                        .heightIn(min = 68.dp)
                                        .padding(horizontal = 16.dp)
                                ) {
                                    if (tab == 0) {
                                        Column(
                                            Modifier.align(Alignment.CenterStart).fillMaxWidth(.52f)
                                        ) {
                                            Label("Pulse", 22, p.text, bold, lettering = 26)
                                            val title = data.str("title")
                                            val sync = data.num("timestamp")?.let { timeText(it) }
                                            if (density.fontScale >= 1.5f && sync != null) {
                                                Label(title, 11, p.muted, medium)
                                                Label(sync, 11, p.muted, medium)
                                            } else {
                                                Label(
                                                    listOfNotNull(title, sync).joinToString(" · "),
                                                    11,
                                                    p.muted,
                                                    medium,
                                                )
                                            }
                                        }
                                    } else {
                                        Box(
                                            Modifier.align(Alignment.CenterStart).fillMaxWidth(.30f)
                                        ) {
                                            ScopeChooser(model)
                                        }
                                        Column(
                                            Modifier.align(Alignment.Center).widthIn(max = 99.dp),
                                            horizontalAlignment = Alignment.CenterHorizontally,
                                        ) {
                                            Label(tabNames[tab], 15, p.text, semi)
                                            Label("$totals 台服务器", 11, p.muted)
                                        }
                                    }
                                    Row(
                                        Modifier.align(Alignment.CenterEnd).glass(),
                                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                                    ) {
                                        when (tab) {
                                            0 -> {
                                                PanelMenu(
                                                    model,
                                                    menu == "panels",
                                                    { menu = if (it) "panels" else "" },
                                                ) {
                                                    modal = "new"
                                                }
                                                PanelButton("settings", "面板设置") {
                                                    menu = "settings"
                                                }
                                            }
                                            2 ->
                                                PanelButton(
                                                    if (sample != null) "renew" else "info",
                                                    if (sample != null) "回到最新" else "采样说明",
                                                    if (sample == null) p.text else p.accent,
                                                ) {
                                                    if (sample == null) menu = "sampling"
                                                    else sample = null
                                                }
                                        }
                                        if (tab < 3)
                                            PanelButton(
                                                if (search) "close" else "search",
                                                if (search) "关闭搜索" else "搜索服务器",
                                            ) {
                                                search = !search
                                                query = ""
                                            }
                                        if (tab == 1)
                                            Box {
                                                PanelButton("list", "跳转到指标") { menu = "jump" }
                                                val visible =
                                                    availableSections(
                                                        model.nodes,
                                                        LocalLayout.current.comparison +
                                                            sections.keys.drop(3),
                                                    )
                                                Dropdown(
                                                    menu == "jump",
                                                    { menu = "" },
                                                    visible.map { sections.getValue(it) },
                                                ) {
                                                    target = visible[it]
                                                }
                                            }
                                    }
                                }
                                if (search)
                                    Tile(
                                        Modifier.padding(horizontal = 16.dp)
                                            .focusRequester(searchField)
                                    ) {
                                        Entry(query, "搜索服务器、地区或分组", "search") { query = it }
                                    }
                            }
                            if (canNavigate && tab == 3) {
                                Manage(
                                    model,
                                    selectedList,
                                    usage,
                                    { usage = it },
                                    { menu = "settings" },
                                )
                            } else if (canNavigate) {
                                PullToRefreshBox(
                                    isRefreshing = refresh && node == null,
                                    onRefresh = ::refreshScreen,
                                    modifier = Modifier.fillMaxSize(),
                                ) {
                                    pageState.SaveableStateProvider("$session:$tab:root") {
                                        when (tab) {
                                            0 ->
                                                Home(
                                                    model,
                                                    query,
                                                    lists[0],
                                                    { server, rect -> open(server, origin = rect) },
                                                    ::compare,
                                                ) {
                                                    closeRoute(2)
                                                    tab = 2
                                                }
                                            1 ->
                                                Compare(
                                                    model,
                                                    query,
                                                    lists[1],
                                                    filter,
                                                    { filter = it },
                                                    target,
                                                    { target = "" },
                                                ) {
                                                    open(it)
                                                }
                                            2 ->
                                                Lines(
                                                    model,
                                                    query,
                                                    lists[2],
                                                    sample,
                                                    reload,
                                                    node == null,
                                                    { sample = it },
                                                ) { server, focus ->
                                                    open(server, focus)
                                                }
                                        }
                                    }
                                }
                            } else
                                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                    if (data.has("problem"))
                                        Column(
                                            Modifier.padding(24.dp),
                                            horizontalAlignment = Alignment.CenterHorizontally,
                                        ) {
                                            Label(data.str("problem"), 16, p.muted, maxLines = 4)
                                            Label(
                                                "重新连接",
                                                17,
                                                p.accent,
                                                modifier =
                                                    Modifier.press { model.action("refresh") }
                                                        .padding(15.dp),
                                            )
                                            Label(
                                                "登录面板",
                                                17,
                                                p.accent,
                                                modifier =
                                                    Modifier.press { modal = "login" }
                                                        .padding(15.dp),
                                            )
                                        }
                                    else CircularProgressIndicator()
                                }
                        }
                    },
                ) {
                    if (node != null && current != null) {
                        Box(Modifier.fillMaxSize().background(p.page)) {
                            PageBackground(true)
                            PullToRefreshBox(
                                isRefreshing = refresh,
                                onRefresh = ::refreshScreen,
                                modifier = Modifier.fillMaxSize().statusBarsPadding(),
                            ) {
                                pageState.SaveableStateProvider("$session:$tab:${current.id}") {
                                    Detail(
                                        model,
                                        node,
                                        detailLists[tab],
                                        current.focus,
                                        reload,
                                        ::back,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        if (canNavigate) Dock(tabNames, tab, count, dock, content, ::select)
    }
    if (menu == "sampling")
        AlertDialog(
            onDismissRequest = { menu = "" },
            title = { Label("线路采样", 18, weight = semi) },
            text = {
                Label(
                    "每根柱子表示该时段内发生丢包的线路数。轻点或横滑可回看。当前只统计在线服务器，历史保留离线前的记录，缺测不计。\n\n折线表示延迟，色带表示丢包。至少有 5 段有效读数，且延迟比这台服务器对应线路的中位数升高至少 20 ms 和 25% 时，显示上箭头。",
                    15,
                    maxLines = 24,
                )
            },
            confirmButton = { TextButton({ menu = "" }) { Text("好") } },
        )
    if (menu == "settings")
        Settings(model, { menu = "" }) {
            if (it != "themes") menu = ""
            modal = it
        }
    if (model.issue.isNotEmpty())
        AlertDialog(
            onDismissRequest = { model.issue = "" },
            title = { Label("Pulse", 18, weight = semi) },
            text = { Label(model.issue, maxLines = 6) },
            confirmButton = { TextButton({ model.issue = "" }) { Text("好") } },
        )
}

@Composable
private fun PanelMenu(
    model: PulseModel,
    visible: Boolean,
    toggle: (Boolean) -> Unit,
    add: () -> Unit,
) {
    val p = ink
    val panels = model.panels
    Box {
        PanelButton("panels", "切换面板") { toggle(true) }
        DropdownMenu(
            visible,
            { toggle(false) },
            shape = RoundedCornerShape(27.dp),
            containerColor = p.card,
            modifier = Modifier.widthIn(min = 245.dp, max = 300.dp),
        ) {
            if (panels.size > 1) {
                DropdownMenuItem(
                    text = { Label("全部面板", 17) },
                    leadingIcon = {
                        Symbol(if (model.state.flag("combined")) "check" else "panels")
                    },
                    onClick = {
                        toggle(false)
                        model.action("select")
                    },
                )
                Rule(16)
            }
            panels.forEach { panel ->
                DropdownMenuItem(
                    text = {
                        Column {
                            Label(panel.str("title"), 17)
                            Label(panel.str("kind"), 13, p.muted)
                        }
                    },
                    leadingIcon = {
                        if (model.selected == panel && !model.state.flag("combined"))
                            Symbol("check")
                        else Spacer(Modifier.width(20.dp))
                    },
                    onClick = {
                        toggle(false)
                        model.action("select", mapOf("id" to panel.str("id")))
                    },
                )
            }
            Rule(16)
            DropdownMenuItem(
                text = { Label("添加面板", 17) },
                leadingIcon = { Symbol("plus") },
                onClick = {
                    toggle(false)
                    add()
                },
            )
        }
    }
}
