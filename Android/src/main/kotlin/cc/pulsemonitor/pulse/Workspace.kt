package cc.pulsemonitor.pulse

import android.os.Build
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
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.*
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.*
import androidx.compose.ui.unit.*
import kotlin.math.*
import kotlinx.coroutines.launch

internal data class NodeRoute(val id: String, val focus: LineFocus? = null)

private val tabNames = listOf("总览", "对比", "线路", "管理")
private val tabIcons = listOf("home", "compare", "lines", "agent")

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
    val totals = data.optJSONArray("servers")?.length() ?: 0
    LaunchedEffect(group) {
        query = ""
        search = false
    }
    LaunchedEffect(count) { if (tab >= count) tab = 0 }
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
    fun open(server: RowData, focus: LineFocus? = null) {
        routes[tab] = NodeRoute(server.str("id"), focus)
        scope.launch { detailLists[tab].scrollToItem(0) }
    }
    fun select(i: Int) {
        if (tab == i) {
            if (node != null) closeRoute(tab)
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
    BackHandler(enabled = current != null || search || tab != 0) {
        when {
            current != null -> closeRoute(tab)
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
            Modifier.fillMaxSize().drawWithContent {
                content.record { this@drawWithContent.drawContent() }
                drawLayer(content)
            }
        ) {
            if (tab == 0 || node != null) PageBackground(node != null)
            Column(Modifier.fillMaxSize().statusBarsPadding()) {
                if (node == null && tab != 3) {
                    Box(
                        Modifier.fillMaxWidth()
                            .padding(top = 5.dp)
                            .heightIn(min = 68.dp)
                            .padding(horizontal = 16.dp)
                    ) {
                        if (tab == 0) {
                            Column(Modifier.align(Alignment.CenterStart).fillMaxWidth(.52f)) {
                                Label("Pulse", 22, p.text, bold)
                                Label(
                                    listOfNotNull(
                                            data.str("title"),
                                            data.num("timestamp")?.let { timeText(it) },
                                        )
                                        .joinToString(" · "),
                                    11,
                                    p.muted,
                                    medium,
                                )
                            }
                        } else {
                            Box(Modifier.align(Alignment.CenterStart).fillMaxWidth(.30f)) {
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
                                    PanelButton("settings", "面板设置") { menu = "settings" }
                                }
                                2 ->
                                    PanelButton(
                                        if (sample != null) "renew" else "info",
                                        if (sample != null) "回到最新" else "采样说明",
                                        if (sample == null) p.text else p.accent,
                                    ) {
                                        if (sample == null) menu = "sampling" else sample = null
                                    }
                            }
                            if (tab < 3)
                                PanelButton(if (search) "close" else "search", "搜索服务器") {
                                    search = !search
                                    query = ""
                                }
                            if (tab == 1)
                                Box {
                                    PanelButton("list", "跳转到指标") { menu = "jump" }
                                    val visible =
                                        availableSections(
                                            model.nodes,
                                            LocalLayout.current.comparison + sections.keys.drop(3),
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
                        Tile(Modifier.padding(horizontal = 16.dp)) {
                            Entry(query, "搜索服务器、地区或分组", "search") { query = it }
                        }
                }
                if (canNavigate && tab == 3) {
                    Manage(model, selectedList, usage, { usage = it }, { menu = "settings" })
                } else if (canNavigate) {
                    PullToRefreshBox(
                        isRefreshing = refresh,
                        onRefresh = {
                            if (!model.busy) {
                                refresh = true
                                if (tab == 2 && node == null) sample = null
                                model.action("refresh") { if (node != null || tab == 2) reload++ }
                            }
                        },
                        modifier = Modifier.fillMaxSize(),
                    ) {
                        LaunchedEffect(model.busy) { if (!model.busy) refresh = false }
                        key(tab, current) {
                            val appearing = remember { Animatable(0f) }
                            LaunchedEffect(Unit) {
                                appearing.animateTo(1f, tween(245, easing = FastOutSlowInEasing))
                            }
                            Box(
                                Modifier.fillMaxSize().graphicsLayer {
                                    alpha = .6f + .4f * appearing.value
                                    val scale =
                                        1 -
                                            (if (current != null) .046f else .012f) *
                                                (1 - appearing.value)
                                    scaleX = scale
                                    scaleY = scale
                                }
                            ) {
                                pageState.SaveableStateProvider("$session:$tab:${current?.id}") {
                                    if (node != null) {
                                        Detail(
                                            model,
                                            node,
                                            detailLists[tab],
                                            current?.focus,
                                            reload,
                                        ) {
                                            closeRoute(tab)
                                        }
                                    } else
                                        when (tab) {
                                            0 ->
                                                Home(
                                                    model,
                                                    query,
                                                    lists[0],
                                                    { open(it) },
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
                                                    { sample = it },
                                                ) { s, focus ->
                                                    open(s, focus)
                                                }
                                        }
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
                                        Modifier.press { model.action("refresh") }.padding(15.dp),
                                )
                                Label(
                                    "登录面板",
                                    17,
                                    p.accent,
                                    modifier = Modifier.press { modal = "login" }.padding(15.dp),
                                )
                            }
                        else CircularProgressIndicator()
                    }
            }
        }
        if (canNavigate) Dock(tab, count, selectedList, content, ::select)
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
            menu = ""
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

// Reuse the content display list. Only blur the pixels below the floating bar.
@Composable
private fun BoxScope.Dock(
    tab: Int,
    count: Int,
    list: LazyListState,
    content: GraphicsLayer,
    select: (Int) -> Unit,
) {
    val p = ink
    val blur = rememberGraphicsLayer()
    val radius = with(LocalDensity.current) { 8.dp.toPx() }
    val collapseAfter = with(LocalDensity.current) { 42.dp.roundToPx() }
    val insets =
        WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding().coerceAtLeast(12.dp)
    var expanded by remember(tab, list) { mutableStateOf(true) }
    LaunchedEffect(list, collapseAfter) {
        snapshotFlow {
            Triple(
                list.lastScrolledForward,
                list.firstVisibleItemIndex > 0 || list.firstVisibleItemScrollOffset > collapseAfter,
                list.isScrollInProgress,
            )
        }
            .collect { (down, away, moving) ->
                if (!away) expanded = true else if (moving) expanded = !down
            }
    }
    val width = if (count == 3) 274.dp else 362.dp
    val progress by
        animateFloatAsState(if (expanded) 1f else 0f, spring(.88f, 480f), label = "dock")
    val indicator by animateFloatAsState(tab.toFloat(), spring(.82f, 560f), label = "selected")
    val scale = progress.coerceIn(0f, 1f)
    val background = if (p.dark) Color(0xFF232326) else Color(0xFFF7F7F8)
    val shouldBlur = Build.VERSION.SDK_INT >= 31
    if (shouldBlur) {
        val effect = remember(radius) { BlurEffect(radius, radius, TileMode.Clamp) }
        SideEffect { blur.renderEffect = effect }
    }
    Box(
        Modifier.align(Alignment.BottomCenter)
            .padding(horizontal = 14.dp)
            .padding(bottom = insets)
            .widthIn(max = width)
            .fillMaxWidth(),
        contentAlignment = Alignment.CenterStart,
    ) {
        BoxWithConstraints(Modifier.fillMaxWidth().height(62.dp)) {
            val available = maxWidth
            val dockWidth = 62.dp + (available - 62.dp) * scale
            val segment = (available - 10.dp) / count
            val cell = 52.dp + (segment - 52.dp) * scale
            val titles = ((scale - .48f) / .52f).coerceIn(0f, 1f)
            val labelOffset = 6.3.dp * LocalDensity.current.fontScale.coerceAtMost(1.5f)
            Box(
                Modifier.width(dockWidth)
                    .height(54.dp + 8.dp * scale)
                    .align(Alignment.CenterStart)
                    .shadow(
                        10.dp,
                        capsule,
                        ambientColor = Color.Black.copy(.14f),
                        spotColor = Color.Black.copy(.13f),
                    )
                    .clip(capsule)
                    .drawBehind {
                        if (shouldBlur && content.size.width > 0) {
                            val x = -(content.size.width - available.toPx()) / 2
                            val y =
                                -content.size.height +
                                    insets.toPx() +
                                    31.dp.toPx() +
                                    size.height / 2
                            blur.record(
                                size = IntSize(size.width.roundToInt(), size.height.roundToInt())
                            ) {
                                translate(x, y) { drawLayer(content) }
                            }
                            drawLayer(blur)
                        }
                    }
                    .background(background.copy(if (shouldBlur) .72f else .95f))
                    .border(
                        .75.dp,
                        Brush.linearGradient(
                            listOf(
                                Color.White.copy(if (p.dark) .22f else .98f),
                                p.text.copy(.16f),
                                Color.White.copy(.52f),
                            )
                        ),
                        capsule,
                    )
            ) {
                // Keep the selected icon on the glass as it contracts into a single button.
                // Interpolate each cell from the same origin so reversing a swipe is continuous.
                Box(
                    Modifier.offset {
                            IntOffset((5.dp + segment * indicator * scale).roundToPx(), 0)
                        }
                        .width(cell)
                        .padding(vertical = 4.dp)
                        .fillMaxHeight()
                        .clip(capsule)
                        .background(Color.Black.copy((if (p.dark) .59f else .074f) * scale))
                )
                repeat(count) { i ->
                    val color by
                        animateColorAsState(
                            if (tab == i) p.accent else p.text,
                            tween(190),
                            label = "tab color",
                        )
                    val interaction =
                        if (scale > .9f)
                            Modifier.semantics { selected = tab == i }.press { select(i) }
                        else Modifier.clearAndSetSemantics {}
                    Box(
                        Modifier.offset(x = 5.dp + segment * i * scale)
                            .width(cell)
                            .fillMaxHeight()
                            .graphicsLayer { alpha = if (tab == i) 1f else titles }
                            .then(interaction),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(Modifier.offset(y = -labelOffset * titles)) {
                            Symbol(tabIcons[i], 26, color)
                        }
                        Label(
                            tabNames[i],
                            10,
                            color,
                            medium,
                            Modifier.offset(y = 13.dp).graphicsLayer { alpha = titles },
                        )
                    }
                }
                if (scale <= .9f) {
                    Box(
                        Modifier.fillMaxSize()
                            .semantics { contentDescription = "展开导航" }
                            .press { expanded = true }
                    )
                }
            }
        }
    }
}
