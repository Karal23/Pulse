package cc.pulsemonitor.pulse

import android.content.ContentResolver
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject

internal val LocalLayout = staticCompositionLocalOf { ThemeLayout() }
internal val homeSections = linkedMapOf("status" to "在线状态", "totals" to "网速与用量", "plans" to "流量与到期")

// Values come from PulseCore's validated schema. The editor can only offer
// built-in views. A v1 document simply uses the original design.
internal data class ThemeDesign(
    val layout: String = "list",
    val gauge: String = "meter",
    val metrics: List<String> = listOf("cpu", "memory", "disk"),
    val rows: List<String> = listOf("speed", "plan"),
    val comparison: String = "heat",
    val history: String = "line",
    val surface: String = "plain",
    val backdrop: String = "glow",
    val skin: ThemeSkin? = null,
) {
    constructor(
        json: RowData
    ) : this(
        json.getString("layout"),
        json.getString("gauge"),
        json.labels("metrics"),
        json.labels("rows"),
        json.getString("comparison"),
        json.getString("history"),
        json.getString("surface"),
        json.getString("backdrop"),
        json.optJSONObject("skin")?.let(::ThemeSkin),
    )

    fun json() =
        JSONObject()
            .put("layout", layout)
            .put("gauge", gauge)
            .put("metrics", JSONArray(metrics))
            .put("rows", JSONArray(rows))
            .put("comparison", comparison)
            .put("history", history)
            .put("surface", surface)
            .put("backdrop", backdrop)
            .put("skin", skin?.json())
}

internal data class ThemeLayout(
    val name: String = "Pulse",
    val light: String = "#055EE3",
    val dark: String = "#4DB0FF",
    val radius: Int = 22,
    val compact: Boolean = false,
    val home: List<String> = homeSections.keys.toList(),
    val comparison: List<String> = sections.keys.take(3),
    val detail: List<String> = detailSections.keys.toList(),
    val style: ThemeDesign = ThemeDesign(),
) {
    constructor(
        json: RowData
    ) : this(
        json.getString("name"),
        json.getString("light"),
        json.getString("dark"),
        json.getInt("radius"),
        json.getBoolean("compact"),
        json.labels("home"),
        json.labels("comparison"),
        json.labels("detail"),
        json.optJSONObject("style")?.let(::ThemeDesign) ?: ThemeDesign(),
    )

    fun tint(night: Boolean) = Color(android.graphics.Color.parseColor(if (night) dark else light))

    fun document(): String =
        JSONObject()
            .put("version", if (style.skin != null) 3 else if (style == ThemeDesign()) 1 else 2)
            .apply { if (style != ThemeDesign()) put("style", style.json()) }
            .put("name", name)
            .put("light", light)
            .put("dark", dark)
            .put("radius", radius)
            .put("compact", compact)
            .put("home", JSONArray(home))
            .put("comparison", JSONArray(comparison))
            .put("detail", JSONArray(detail))
            .let { if (style.skin == null) it.toString(2) else it.toString() }

    companion object {
        fun read(text: String): ThemeLayout {
            val result = Bridge.execute("theme", mapOf("document" to text))
            require(!result.has("error")) { result.str("error") }
            return ThemeLayout(result)
        }

        fun fromFile(resolver: ContentResolver, uri: Uri): ThemeLayout {
            val bytes = ByteArray(32769)
            var offset = 0
            requireNotNull(resolver.openInputStream(uri)) { "无法打开文件。" }
                .use { input ->
                    while (offset < bytes.size) {
                        val n = input.read(bytes, offset, bytes.size - offset)
                        if (n <= 0) break
                        offset += n
                    }
                }
            require(offset < bytes.size) { "主题文件不能超过 32 KB。" }
            return read(bytes.decodeToString(0, offset, throwOnInvalidSequence = true))
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ThemePage(model: PulseModel, close: () -> Unit) {
    BackHandler { close() }
    val p = ink
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val resolver = context.contentResolver
    var draft by remember { mutableStateOf(model.theme) }
    var tab by remember { mutableIntStateOf(0) }
    var notice by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var previous by remember { mutableStateOf<ThemeLayout?>(null) }
    var customizing by remember { mutableStateOf(false) }
    var library by remember { mutableStateOf(false) }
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
    val open =
        rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
            if (uri != null)
                process {
                    draft = withContext(Dispatchers.IO) { ThemeLayout.fromFile(resolver, uri) }
                }
        }
    val export =
        rememberLauncherForActivityResult(
            ActivityResultContracts.CreateDocument("application/vnd.pulsemonitor.theme")
        ) { uri ->
            if (uri != null)
                process {
                    val content = draft.document()
                    withContext(Dispatchers.IO) {
                        val checked = ThemeLayout.read(content)
                        checkNotNull(resolver.openOutputStream(uri, "wt")).use {
                            it.write(checked.document().toByteArray())
                        }
                    }
                    notice = "主题已导出。"
                }
        }
    Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
        Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 9.dp).height(46.dp)) {
            Box(Modifier.glass().align(Alignment.CenterStart)) {
                PanelButton("back", "返回", action = close)
            }
            Label("主题与布局", 17, p.text, semi, Modifier.align(Alignment.Center))
            Label(
                if (draft == model.theme) "完成" else "应用",
                16,
                p.accent,
                semi,
                Modifier.align(Alignment.CenterEnd)
                    .glass()
                    .press(!busy) {
                        process {
                            val content = draft.document()
                            val theme = withContext(Dispatchers.IO) { ThemeLayout.read(content) }
                            model.applyTheme(theme)
                            close()
                        }
                    }
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            )
        }
        Column(
            Modifier.verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(top = 12.dp, bottom = 36.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            val tint = draft.tint(p.dark)
            val applied = !customizing && previous != null && draft == model.theme
            Row(
                Modifier.heightIn(min = 40.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    Modifier.size(16.dp).background(tint, capsule),
                    contentAlignment = Alignment.Center,
                ) {
                    if (applied) Symbol("check", 12, p.page)
                }
                if (customizing) {
                    BasicTextField(
                        draft.name,
                        { draft = draft.copy(name = it) },
                        Modifier.weight(1f).semantics { contentDescription = "主题名称" },
                        singleLine = true,
                        cursorBrush = SolidColor(tint),
                        textStyle = TextStyle(fontSize = 21.sp, fontWeight = bold, color = p.text),
                        decorationBox = { text ->
                            Box {
                                if (draft.name.isEmpty()) Label("主题名称", 21, p.muted, bold)
                                text()
                            }
                        },
                    )
                    Label(
                        "收起",
                        16,
                        tint,
                        medium,
                        Modifier.press { customizing = false }.padding(6.dp),
                    )
                } else {
                    val title =
                        if (applied)
                            Modifier.clearAndSetSemantics {
                                contentDescription = "已应用「${draft.name}」"
                                liveRegion = LiveRegionMode.Polite
                            }
                        else Modifier
                    Label(draft.name, 21, p.text, bold, Modifier.weight(1f).then(title))
                    val undo = previous
                    if (undo != null && draft == model.theme) {
                        Label(
                            "撤销导入",
                            15,
                            tint,
                            medium,
                            Modifier.press(!busy) {
                                    model.applyTheme(undo)
                                    draft = undo
                                    previous = null
                                }
                                .padding(vertical = 6.dp),
                        )
                    } else Label(if (draft == model.theme) "使用中" else "预览", 14, p.muted)
                }
            }
            if (customizing) {
                Segments(listOf("总览", "对比", "单机"), tab) { tab = it }
            } else {
                RepositoryField(tint, busy, { busy = it }) { selected ->
                    previous = model.theme
                    model.applyTheme(selected)
                    draft = selected
                    customizing = false
                    tab = 0
                }
            }
            ThemeDisplay(draft, if (customizing) tab else 0)
            if (!customizing) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    model.presets.forEach { preset ->
                        val active = preset == draft
                        Column(
                            Modifier.weight(1f)
                                .clip(RoundedCornerShape(19.dp))
                                .background(p.card)
                                .border(
                                    if (active) 2.dp else .6.dp,
                                    if (active) tint else p.stroke,
                                    RoundedCornerShape(19.dp),
                                )
                                .press(!busy) { draft = preset }
                                .padding(vertical = 10.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Box(
                                Modifier.size(32.dp)
                                    .background(
                                        Brush.linearGradient(
                                            listOf(preset.tint(false), preset.tint(true))
                                        ),
                                        capsule,
                                    )
                            )
                            Label(preset.name, 15, p.text, medium)
                        }
                    }
                }
            }
            if (customizing) {
                ThemeControls(draft.style, tab) { draft = draft.copy(style = it) }
                val labels =
                    when (tab) {
                        0 -> homeSections
                        1 -> sections
                        else -> detailSections
                    }
                val order =
                    when (tab) {
                        0 -> draft.home
                        1 -> draft.comparison
                        else -> draft.detail
                    }
                fun update(keys: List<String>) {
                    draft =
                        when (tab) {
                            0 -> draft.copy(home = keys)
                            1 -> draft.copy(comparison = keys)
                            else -> draft.copy(detail = keys)
                        }
                }
                Column(
                    verticalArrangement = Arrangement.spacedBy(if (draft.compact) 6.dp else 11.dp)
                ) {
                    for ((i, key) in order.withIndex()) {
                        key(key) {
                            Row(
                                Modifier.fillMaxWidth()
                                    .clip(RoundedCornerShape(draft.radius.dp))
                                    .background(p.card)
                                    .padding(
                                        start = 15.dp,
                                        end = 6.dp,
                                        top = if (draft.compact) 4.dp else 10.dp,
                                        bottom = if (draft.compact) 4.dp else 10.dp,
                                    ),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                val title = labels.getValue(key)
                                Symbol(
                                    when (key) {
                                        "status" -> "home"
                                        "plans",
                                        "plan" -> "calendar"
                                        "machine",
                                        "resources" -> "cpu"
                                        "lines" -> "lines"
                                        else -> "transfer"
                                    },
                                    19,
                                    tint,
                                )
                                Column(Modifier.weight(1f)) {
                                    Label(title, 16, p.text, semi)
                                    Label(
                                        when (key) {
                                            "status" -> "6 台全部在线"
                                            "plans",
                                            "plan" -> "630 GB · 3 天后到期"
                                            "resources" -> "CPU 14% · 内存 36%"
                                            "machine" -> "8 核 · 16 GB"
                                            "lines" -> "28 ms · 0% 丢包"
                                            else -> "↓ 628 KB/s · ↑ 6 MB/s"
                                        },
                                        12,
                                        p.muted,
                                    )
                                }
                                if (tab == 0 && key != "status")
                                    PanelButton("close", "隐藏" + title, p.muted, 17) {
                                        update(order - key)
                                    }
                                if (i > 0)
                                    PanelButton("upSmall", "上移" + title, tint, 19) {
                                        update(
                                            order.toMutableList().apply { add(i - 1, removeAt(i)) }
                                        )
                                    }
                                if (i < order.lastIndex)
                                    PanelButton("downSmall", "下移" + title, tint, 19) {
                                        update(
                                            order.toMutableList().apply { add(i + 1, removeAt(i)) }
                                        )
                                    }
                            }
                        }
                    }
                    if (tab == 0)
                        for (key in homeSections.keys - order.toSet()) {
                            Label(
                                "＋  " + homeSections[key],
                                15,
                                tint,
                                modifier = Modifier.press { update(order + key) }.padding(12.dp),
                            )
                        }
                }
                MaterialControls(draft.style) { draft = draft.copy(style = it) }
                Tile {
                    Row(
                        Modifier.fillMaxWidth()
                            .padding(start = 16.dp, end = 8.dp, top = 4.dp, bottom = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Label("强调色", 16, p.text, modifier = Modifier.weight(1f))
                        model.accents.forEach { pair ->
                            val light = pair.str("light")
                            val dark = pair.str("dark")
                            val on = draft.light == light && draft.dark == dark
                            Box(
                                Modifier.size(44.dp)
                                    .semantics {
                                        selected = on
                                        contentDescription = pair.str("name")
                                    }
                                    .press { draft = draft.copy(light = light, dark = dark) },
                                contentAlignment = Alignment.Center,
                            ) {
                                Box(
                                    Modifier.size(26.dp)
                                        .background(
                                            Color(
                                                android.graphics.Color.parseColor(
                                                    if (p.dark) dark else light
                                                )
                                            ),
                                            capsule,
                                        )
                                )
                                if (on)
                                    Symbol("check", 16, if (p.dark) Color.Black else Color.White)
                            }
                        }
                    }
                    Rule(16)
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 5.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Label("紧凑排列", 16, p.text, modifier = Modifier.weight(1f))
                        PulseToggle(draft.compact, tint, "紧凑排列") {
                            draft = draft.copy(compact = it)
                        }
                    }
                    Rule(16)
                    Row(
                        Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(15.dp),
                    ) {
                        Label("圆角", 16)
                        Slider(
                            draft.radius.toFloat(),
                            { draft = draft.copy(radius = it.toInt()) },
                            Modifier.weight(1f).semantics { contentDescription = "圆角" },
                            valueRange = 12f..30f,
                            steps = 17,
                            thumb = {
                                Box(
                                    Modifier.size(34.dp, 24.dp)
                                        .shadow(4.dp, capsule)
                                        .background(Color.White, capsule)
                                )
                            },
                            track = {
                                Box(
                                    Modifier.fillMaxWidth()
                                        .height(5.dp)
                                        .background(p.stroke, capsule)
                                ) {
                                    Box(
                                        Modifier.fillMaxWidth((draft.radius - 12f) / 18f)
                                            .fillMaxHeight()
                                            .background(tint, capsule)
                                    )
                                }
                            },
                        )
                        Label(draft.radius.toString(), 15, p.muted)
                    }
                }
            }
            Row(
                Modifier.fillMaxWidth().clip(capsule).background(p.card),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (model.recent.isNotEmpty()) {
                    Box(Modifier.weight(1f)) {
                        Label(
                            "我的主题",
                            16,
                            tint,
                            medium,
                            Modifier.fillMaxWidth()
                                .press(!busy) { library = true }
                                .padding(vertical = 14.dp),
                            align = TextAlign.Center,
                        )
                        Dropdown(library, { library = false }, model.recent.map { it.name }) {
                            draft = model.recent[it]
                        }
                    }
                    Box(Modifier.width(1.dp).height(22.dp).background(p.stroke))
                }
                Label(
                    "本地文件",
                    16,
                    tint,
                    medium,
                    Modifier.weight(1f)
                        .press(!busy) { open.launch(arrayOf("*/*")) }
                        .padding(vertical = 14.dp),
                    align = TextAlign.Center,
                )
                Box(Modifier.width(1.dp).height(22.dp).background(p.stroke))
                Label(
                    "导出主题",
                    16,
                    tint,
                    medium,
                    Modifier.weight(1f)
                        .press(!busy) { export.launch("Pulse-${draft.name}.pulsetheme") }
                        .padding(vertical = 14.dp),
                    align = TextAlign.Center,
                )
            }
            if (!customizing) {
                Row(
                    Modifier.fillMaxWidth().press(!busy) { customizing = true }.padding(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Label("自定义", 17, tint, semi, Modifier.weight(1f))
                    Symbol("chevron", 17, p.text)
                }
                return@Column
            }
            Label(
                "恢复默认",
                16,
                p.accent,
                medium,
                Modifier.fillMaxWidth().press { draft = ThemeLayout() }.padding(vertical = 10.dp),
                align = TextAlign.Center,
            )
        }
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
internal fun PulseToggle(on: Boolean, tint: Color, label: String, change: (Boolean) -> Unit) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val thumb by
        animateFloatAsState(if (pressed) 1.14f else 1f, spring(.8f, 700f), label = "switch press")
    val x by animateDpAsState(if (on) 21.dp else 0.dp, spring(.84f, 540f), label = "switch")
    val color by
        animateColorAsState(
            if (on) tint else ink.text.copy(.22f),
            tween(160),
            label = "switch tint",
        )
    Box(
        Modifier.size(58.dp, 44.dp)
            .semantics { contentDescription = label }
            .toggleable(
                value = on,
                role = Role.Switch,
                onValueChange = change,
                interactionSource = interaction,
                indication = null,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier.size(58.dp, 29.dp).background(color, capsule).padding(horizontal = 3.dp),
            contentAlignment = Alignment.CenterStart,
        ) {
            Box(
                Modifier.offset { IntOffset(x.roundToPx(), 0) }
                    .size(31.dp, 23.dp)
                    .graphicsLayer {
                        scaleX = thumb
                        scaleY = thumb
                    }
                    .shadow(2.dp, capsule)
                    .background(Color.White, capsule)
            )
        }
    }
}
