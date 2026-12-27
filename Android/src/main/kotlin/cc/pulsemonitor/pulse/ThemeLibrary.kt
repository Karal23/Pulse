package cc.pulsemonitor.pulse

import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.*
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import kotlinx.coroutines.*

// Match ThemeLibrary's non-destructive import policy, including the 32-scalar
// limit. Validation and document parsing are still handled by PulseCore.
internal fun List<ThemeLayout>.saving(
    incoming: ThemeLayout,
    presets: List<ThemeLayout>,
    replacing: ThemeLayout? = null,
): List<ThemeLayout> {
    var item = ThemeLayout.read(incoming.copy(name = incoming.name.trim(' ')).document())
    val base = item.name
    val existing = associateBy { it.name }
    var suffix = 1
    while (true) {
        val other = existing[item.name]
        if (other != null) {
            if (other == item || other == replacing) break
        } else if (presets.none { it.name == item.name }) break
        val end = " " + (++suffix)
        val limit = minOf(base.codePointCount(0, base.length), 32 - end.length)
        item = item.copy(name = base.substring(0, base.offsetByCodePoints(0, limit)) + end)
    }
    if (suffix > 1) item = ThemeLayout.read(item.document())
    return listOf(item) + filterNot { it.name == item.name }
}

@Composable
internal fun ThemePage(model: PulseModel, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val resolver = context.contentResolver
    val list = rememberLazyListState()
    var library by remember { mutableStateOf(emptyList<ThemeLayout>()) }
    var inspecting by remember { mutableStateOf<ThemeLayout?>(null) }
    var previous by remember { mutableStateOf<ThemeLayout?>(null) }
    var deletion by remember { mutableStateOf<ThemeLayout?>(null) }
    var exportItem by remember { mutableStateOf<ThemeLayout?>(null) }
    var notice by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(true) }

    LaunchedEffect(model) {
        library = model.savedThemes()
        busy = false
    }

    fun back() {
        if (inspecting == null) close() else inspecting = null
    }
    BackHandler { back() }

    fun process(action: suspend () -> Unit) {
        scope.launch {
            busy = true
            try {
                action()
            } catch (e: CancellationException) {
                throw e
            } catch (e: IllegalArgumentException) {
                notice = e.message ?: "主题格式有误。"
            } catch (_: Exception) {
                notice = "无法读写主题文件。请选择有效的 Pulse 主题。"
            } finally {
                busy = false
            }
        }
    }

    fun apply(item: ThemeLayout) {
        if (item == model.theme) return
        previous = model.theme
        model.applyTheme(item)
    }

    suspend fun store(item: ThemeLayout, replacing: ThemeLayout? = null): ThemeLayout {
        val next =
            withContext(Dispatchers.Default) { library.saving(item, model.presets, replacing) }
        model.saveThemes(next)
        library = next
        if (replacing != null && previous == replacing && replacing !in next) previous = null
        list.requestScrollToItem(0)
        return next.first()
    }

    val open =
        rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
            if (uri != null)
                process {
                    val selected =
                        withContext(Dispatchers.IO) { ThemeLayout.fromFile(resolver, uri) }
                    store(selected)
                }
        }
    val export =
        rememberLauncherForActivityResult(
            ActivityResultContracts.CreateDocument("application/vnd.pulsemonitor.theme")
        ) { uri ->
            val item = exportItem
            exportItem = null
            if (uri != null && item != null)
                process {
                    withContext(Dispatchers.IO) {
                        val bytes = ThemeLayout.read(item.document()).document().toByteArray()
                        checkNotNull(resolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                    }
                    notice = "主题已导出。"
                }
        }

    AnimatedContent(
        targetState = inspecting,
        modifier = Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().imePadding(),
        transitionSpec = {
            val direction = if (targetState != null) 1 else -1
            (slideInHorizontally(tween(265)) { direction * it / 3 } + fadeIn(tween(200)))
                .togetherWith(
                    slideOutHorizontally(tween(250)) { -direction * it / 4 } + fadeOut(tween(155))
                )
        },
        label = "theme preview",
    ) { item ->
        if (item != null) {
            ThemeEditor(model, item, busy, ::back) { draft, activate ->
                process {
                    val original = item.takeIf { it != model.theme && it in library }
                    val saved = if (draft == item) item else store(draft, original)
                    if (activate) apply(saved)
                    inspecting = null
                }
            }
        } else {
            val p = ink
            Column(Modifier.fillMaxSize()) {
                ThemeHeader("主题与布局", close) {
                    previous?.let { prior ->
                        Box(Modifier.glass()) {
                            PanelButton("undo", "撤销应用", p.accent, 21) {
                                if (!busy) {
                                    model.applyTheme(prior)
                                    previous = null
                                }
                            }
                        }
                    }
                }
                @Composable
                fun RowFor(theme: ThemeLayout, custom: Boolean) {
                    ThemeRow(
                        theme,
                        theme == model.theme,
                        busy,
                        inspect = { inspecting = theme },
                        activate = { apply(theme) },
                        export = {
                            exportItem = theme
                            export.launch("Pulse-" + theme.name + ".pulsetheme")
                        },
                        delete = if (custom) ({ deletion = theme }) else null,
                    )
                }
                LazyColumn(
                    state = list,
                    contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 22.dp),
                ) {
                    item("imports") {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Label("我的主题", 15, p.muted, medium, Modifier.weight(1f))
                            Row(
                                Modifier.press(!busy) { open.launch(arrayOf("*/*")) }
                                    .heightIn(min = 44.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Symbol("file", 18, p.accent)
                                Label("本地文件", 15, p.accent, medium)
                            }
                        }
                        RepositoryField(p.accent, busy, { busy = it }) { store(it) }
                        if (library.isNotEmpty()) Spacer(Modifier.height(10.dp))
                    }
                    itemsIndexed(library, key = { _, theme -> "saved-" + theme.name }) { i, theme ->
                        ThemeGroupRow(i, library.size, Modifier.animateItem()) {
                            RowFor(theme, true)
                        }
                    }
                    item("built-in") {
                        Label(
                            "内置主题",
                            15,
                            p.muted,
                            medium,
                            Modifier.padding(start = 16.dp, top = 26.dp, bottom = 10.dp),
                        )
                    }
                    itemsIndexed(model.presets, key = { _, theme -> "built-in-" + theme.name }) {
                        i,
                        theme ->
                        ThemeGroupRow(i, model.presets.size) { RowFor(theme, false) }
                    }
                }
            }
        }
    }
    deletion?.let { item ->
        val active = item == model.theme
        AlertDialog(
            onDismissRequest = { deletion = null },
            title = { Label("删除「" + item.name + "」？", 17, weight = semi, maxLines = 3) },
            text = {
                Label(
                    if (active) "正在使用这个主题，删除后将切换到 Pulse。" else "只从我的主题中移除，已导出的文件会保留。",
                    maxLines = 4,
                )
            },
            dismissButton = { TextButton({ deletion = null }) { Text("取消") } },
            confirmButton = {
                TextButton({
                    deletion = null
                    process {
                        val next = library - item
                        model.saveThemes(next)
                        library = next
                        if (active) model.applyTheme(ThemeLayout())
                        if (active || item == previous) previous = null
                    }
                }) {
                    Text(if (active) "删除并恢复 Pulse" else "删除", color = ink.danger)
                }
            },
        )
    }
    if (notice.isNotEmpty())
        AlertDialog(
            onDismissRequest = { notice = "" },
            title = { Label("主题与布局", 17, weight = semi) },
            text = { Label(notice, maxLines = 6) },
            confirmButton = { TextButton({ notice = "" }) { Text("好") } },
        )
}

@Composable
internal fun ThemeHeader(title: String, back: () -> Unit, action: @Composable () -> Unit) {
    Box(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 9.dp).heightIn(min = 46.dp)
    ) {
        Box(Modifier.glass().align(Alignment.CenterStart)) {
            PanelButton("back", "返回", action = back)
        }
        Label(title, 17, ink.text, semi, Modifier.align(Alignment.Center))
        Box(Modifier.align(Alignment.CenterEnd)) { action() }
    }
}

@Composable
private fun ThemeGroupRow(
    index: Int,
    count: Int,
    modifier: Modifier = Modifier,
    row: @Composable () -> Unit,
) {
    val top = if (index == 0) 22.dp else 0.dp
    val bottom = if (index == count - 1) 22.dp else 0.dp
    Column(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(top, top, bottom, bottom))
            .background(ink.card)
    ) {
        if (index != 0) Rule(90)
        row()
    }
}

@Composable
private fun ThemeRow(
    item: ThemeLayout,
    current: Boolean,
    busy: Boolean,
    inspect: () -> Unit,
    activate: () -> Unit,
    export: () -> Unit,
    delete: (() -> Unit)?,
) {
    val p = ink
    var menu by remember { mutableStateOf(false) }
    val layout = if (item.style.layout == "grid") "双列" else "单列"
    val gauge =
        when (item.style.gauge) {
            "meter" -> "比例条"
            "ring" -> "圆环"
            else -> "数字"
        }
    val stacked = LocalDensity.current.fontScale >= 1.5f
    FlowRow(
        Modifier.fillMaxWidth().padding(start = 14.dp, end = 4.dp),
        maxItemsInEachRow = if (stacked) 1 else 2,
        itemVerticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(
            Modifier.weight(1f)
                .semantics { selected = current }
                .press(!busy, inspect)
                .padding(vertical = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ThemeThumbnail(item)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Label(item.name, 17, p.text, semi, maxLines = if (stacked) Int.MAX_VALUE else 2)
                Label("$layout · $gauge", 13, p.muted, maxLines = 2)
            }
        }
        Row(
            if (stacked) Modifier.fillMaxWidth().padding(bottom = 8.dp) else Modifier,
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (current) {
                Symbol("check", 18, p.accent)
                Label("使用中", 15, p.accent, semi)
            } else {
                Box(
                    Modifier.heightIn(min = 44.dp)
                        .semantics { contentDescription = "应用" + item.name }
                        .press(!busy, activate),
                    contentAlignment = Alignment.Center,
                ) {
                    Label(
                        "应用",
                        15,
                        p.accent,
                        medium,
                        Modifier.background(p.accent.copy(.11f), capsule)
                            .padding(horizontal = 12.dp, vertical = 7.dp),
                    )
                }
            }
            if (stacked) Spacer(Modifier.weight(1f))
            Box {
                PanelButton("more", item.name + "，更多操作", p.muted, 19) {
                    if (!busy) menu = true
                }
                DropdownMenu(
                    menu,
                    onDismissRequest = { menu = false },
                    shape = RoundedCornerShape(22.dp),
                    containerColor = p.card,
                    modifier = Modifier.widthIn(min = 172.dp),
                ) {
                    DropdownMenuItem(
                        text = { Label("预览与调整") },
                        leadingIcon = { Symbol("pencil") },
                        onClick = {
                            menu = false
                            inspect()
                        },
                    )
                    DropdownMenuItem(
                        text = { Label("导出主题") },
                        leadingIcon = { Symbol("share") },
                        onClick = {
                            menu = false
                            export()
                        },
                    )
                    if (delete != null) {
                        Rule(16)
                        DropdownMenuItem(
                            text = { Label("删除主题", color = p.danger) },
                            leadingIcon = { Symbol("trash", 20, p.danger) },
                            onClick = {
                                menu = false
                                delete()
                            },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun ThemeThumbnail(theme: ThemeLayout) {
    val night = ink.dark
    val tile = remember(theme, night) { Ink(night, theme.tint(night), theme.style.skin) }
    val image = theme.style.skin?.header
    val shape = RoundedCornerShape(12.dp)
    Box(
        Modifier.size(64.dp, 50.dp)
            .clip(shape)
            .background(if (image != null) tile.page else tile.accent.copy(.13f))
            .border(.5.dp, ink.stroke, shape)
            .clearAndSetSemantics {},
        contentAlignment = Alignment.Center,
    ) {
        if (image != null) {
            CompositionLocalProvider(LocalPalette provides tile) {
                ThemeIllustration(image, Modifier.padding(3.dp), live = false)
            }
        } else {
            Column(
                Modifier.fillMaxSize().padding(7.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Spacer(Modifier.size(21.dp, 3.dp).background(tile.accent, capsule))
                Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                    repeat(if (theme.style.layout == "grid") 2 else 1) {
                        Box(
                            Modifier.weight(1f)
                                .fillMaxHeight()
                                .background(ink.card, RoundedCornerShape((theme.radius / 4f).dp)),
                            contentAlignment = Alignment.Center,
                        ) {
                            when (theme.style.gauge) {
                                "ring" ->
                                    Canvas(Modifier.size(12.dp)) {
                                        drawArc(
                                            tile.accent,
                                            -90f,
                                            263f,
                                            false,
                                            style = Stroke(2.dp.toPx(), cap = StrokeCap.Round),
                                        )
                                    }
                                "value" -> Label("72", 10, tile.accent, bold)
                                else ->
                                    Column(
                                        Modifier.fillMaxWidth().padding(horizontal = 5.dp),
                                        verticalArrangement = Arrangement.spacedBy(4.dp),
                                    ) {
                                        Spacer(
                                            Modifier.fillMaxWidth()
                                                .height(3.dp)
                                                .background(tile.accent, capsule)
                                        )
                                        Spacer(
                                            Modifier.fillMaxWidth()
                                                .padding(end = 6.dp)
                                                .height(3.dp)
                                                .background(tile.accent.copy(.55f), capsule)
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
