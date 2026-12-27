package cc.pulsemonitor.pulse

import android.content.ContentResolver
import android.net.Uri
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
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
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
internal fun ThemeEditor(
    model: PulseModel,
    original: ThemeLayout,
    busy: Boolean,
    back: () -> Unit,
    commit: (ThemeLayout, Boolean) -> Unit,
) {
    val p = ink
    val tint = p.accent
    var draft by remember { mutableStateOf(original) }
    var tab by remember { mutableIntStateOf(0) }
    var previewDark by remember { mutableStateOf(p.dark) }
    val copy = original == model.theme || original in model.presets || draft.name != original.name
    val scroll = rememberScrollState()
    LaunchedEffect(tab) { if (scroll.value != 0) scroll.animateScrollTo(0) }

    @Composable
    fun Preview() {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                Modifier.fillMaxWidth().padding(start = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Symbol("pencil", 17, p.muted)
                BasicTextField(
                    draft.name,
                    { draft = draft.copy(name = it) },
                    Modifier.weight(1f).semantics { contentDescription = "主题名称" },
                    singleLine = true,
                    cursorBrush = SolidColor(tint),
                    textStyle = TextStyle(fontSize = 17.sp, fontWeight = semi, color = p.text),
                    decorationBox = { text ->
                        Box {
                            if (draft.name.isEmpty()) Label("主题名称", 17, p.muted, semi)
                            text()
                        }
                    },
                )
                if (draft != original)
                    Label(
                        if (copy) "存为副本" else "保存",
                        15,
                        tint,
                        medium,
                        Modifier.press(!busy) { commit(draft, false) }.padding(vertical = 12.dp),
                    )
                PanelButton(
                    if (previewDark) "sun" else "moon",
                    if (previewDark) "预览浅色" else "预览深色",
                    tint,
                    20,
                ) {
                    previewDark = !previewDark
                }
            }
            Segments(listOf("总览", "对比", "单机"), tab) { tab = it }
            ThemeDisplay(draft, tab, previewDark)
        }
    }

    Column(Modifier.fillMaxSize()) {
        ThemeHeader("预览与调整", back) {
            Label(
                if (draft == model.theme) "完成" else "应用",
                16,
                if (p.dark) Color.Black else Color.White,
                semi,
                Modifier.clip(capsule)
                    .background(tint)
                    .press(!busy) { commit(draft, true) }
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            )
        }
        BoxWithConstraints(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
            val pinned = maxHeight > 600.dp && LocalDensity.current.fontScale < 1.25f
            Column(Modifier.fillMaxSize()) {
                if (pinned) {
                    Preview()
                    Spacer(Modifier.height(14.dp))
                }
                Column(
                    Modifier.verticalScroll(scroll).padding(bottom = 28.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    if (!pinned) Preview()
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
                        verticalArrangement =
                            Arrangement.spacedBy(if (draft.compact) 6.dp else 11.dp)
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
                                                order.toMutableList().apply {
                                                    add(i - 1, removeAt(i))
                                                }
                                            )
                                        }
                                    if (i < order.lastIndex)
                                        PanelButton("downSmall", "下移" + title, tint, 19) {
                                            update(
                                                order.toMutableList().apply {
                                                    add(i + 1, removeAt(i))
                                                }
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
                                    modifier =
                                        Modifier.press { update(order + key) }.padding(12.dp),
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
                                        Symbol(
                                            "check",
                                            16,
                                            if (p.dark) Color.Black else Color.White,
                                        )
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
                    Label(
                        "还原更改",
                        16,
                        if (original == draft) p.muted else tint,
                        medium,
                        Modifier.fillMaxWidth()
                            .press(original != draft) { draft = original }
                            .padding(vertical = 12.dp),
                        align = TextAlign.Center,
                    )
                }
            }
        }
    }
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
