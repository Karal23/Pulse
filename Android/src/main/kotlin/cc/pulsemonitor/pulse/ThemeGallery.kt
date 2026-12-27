package cc.pulsemonitor.pulse

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.*
import kotlinx.coroutines.*
import org.json.*

@Composable
internal fun RepositoryField(
    tint: Color,
    busy: Boolean,
    processing: (Boolean) -> Unit,
    receive: suspend (ThemeLayout) -> Unit,
) {
    val p = ink
    val scope = rememberCoroutineScope()
    val focus = LocalFocusManager.current
    var address by remember { mutableStateOf("") }
    var error by remember { mutableStateOf("") }
    var options by remember { mutableStateOf(emptyList<RowData>()) }
    var request by remember { mutableStateOf<Job?>(null) }

    fun load(choice: String? = null) {
        if (busy || address.isBlank()) return
        focus.clearFocus()
        error = ""
        options = emptyList()
        processing(true)
        request = scope.launch {
            try {
                val fields = mutableMapOf("address" to address.trim())
                if (choice != null) fields["choice"] = choice
                val result = Bridge.downloadTheme(fields)
                ensureActive()
                when {
                    result.has("error") -> error = result.str("error")
                    result.has("choices") -> options = result.rows("choices")
                    else -> {
                        val theme = ThemeLayout(result)
                        receive(theme)
                        address = ""
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                error = "暂时无法导入主题，请稍后再试。"
            } finally {
                processing(false)
                request = null
            }
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Box {
            Row(
                Modifier.fillMaxWidth()
                    .background(p.card, RoundedCornerShape(21.dp))
                    .padding(start = 15.dp, end = 8.dp, top = 5.dp, bottom = 5.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Symbol("link", 19, p.muted)
                BasicTextField(
                    address,
                    {
                        address = it
                        error = ""
                    },
                    Modifier.weight(1f)
                        .semantics { contentDescription = "GitHub 仓库地址" }
                        .padding(vertical = 10.dp),
                    enabled = !busy,
                    singleLine = true,
                    keyboardOptions =
                        KeyboardOptions(
                            autoCorrectEnabled = false,
                            keyboardType = KeyboardType.Uri,
                            imeAction = ImeAction.Go,
                        ),
                    keyboardActions = KeyboardActions(onGo = { load() }),
                    cursorBrush = SolidColor(tint),
                    textStyle = TextStyle(fontSize = 16.sp, color = p.text),
                    decorationBox = { field ->
                        Box(
                            Modifier.heightIn(min = with(LocalDensity.current) { 24.sp.toDp() }),
                            contentAlignment = Alignment.CenterStart,
                        ) {
                            if (address.isEmpty()) Label("GitHub 仓库地址", 16, p.muted)
                            field()
                        }
                    },
                )
                if (request != null) {
                    CircularProgressIndicator(
                        Modifier.size(17.dp),
                        color = tint,
                        strokeWidth = 2.dp,
                    )
                    Label(
                        "取消",
                        15,
                        tint,
                        medium,
                        Modifier.press { request?.cancel() }.padding(8.dp),
                    )
                } else {
                    val enabled = !busy && address.isNotBlank()
                    Label(
                        "导入",
                        16,
                        if (enabled) p.page else p.hint,
                        medium,
                        Modifier.background(if (enabled) tint else p.stroke, capsule)
                            .press(enabled) { load() }
                            .padding(horizontal = 15.dp, vertical = 8.dp),
                    )
                }
            }
            val choices = options
            Dropdown(
                choices.isNotEmpty(),
                { options = emptyList() },
                choices.map { it.str("title") },
            ) {
                load(choices[it].str("path"))
            }
        }
        if (error.isNotBlank())
            Label(error, 13, p.danger, modifier = Modifier.padding(horizontal = 8.dp), maxLines = 4)
    }
}

private fun sample(second: Boolean): RowData =
    JSONObject().apply {
        put("online", true)
        put("name", if (second) "沪港中转" else "华东 · 生产")
        put("cpu", if (second) 16 else 71)
        put("memory", if (second) 42 else 65)
        put("disk", if (second) 51 else 38)
        put("swap", if (second) 3 else 13)
        put("utilization", if (second) 26 else 5)
        put("percent", if (second) 83 else 52)
        put("limit", 200.0 * 1073741824)
        put("remaining", (if (second) 34.0 else 114.0) * 1073741824)
        put("up", if (second) 122800 else 16200)
        put("down", if (second) 29000 else 94400)
        put("days", if (second) 28 else 16)
        put("countdown", if (second) "28 天后到期" else "16 天后到期")
        put(
            "lines",
            JSONArray().put(JSONObject().put("active", true).put("ping", 42).put("loss", 0)),
        )
    }

@Composable
internal fun ThemeDisplay(theme: ThemeLayout, tab: Int, dark: Boolean) {
    val first = remember { sample(false) }
    val second = remember { sample(true) }
    PulseAppearance(dark, theme) {
        val p = ink
        Box(
            Modifier.fillMaxWidth()
                .clip(RoundedCornerShape((theme.radius + 8).dp))
                .clearAndSetSemantics { contentDescription = "主题预览，示例数据" }
        ) {
            Box(Modifier.matchParentSize()) { PageBackground() }
            BoxWithConstraints(Modifier.padding(8.dp).fillMaxWidth()) {
                when (tab) {
                    0 ->
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            val banner = p.skin?.header
                            if (banner != null && LocalDensity.current.fontScale < 1.18f) {
                                Row(
                                    Modifier.fillMaxWidth().padding(horizontal = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Spacer(Modifier.size(10.dp).background(p.ocean, capsule))
                                    Label(
                                        "6 台全部在线",
                                        17,
                                        p.text,
                                        semi,
                                        Modifier.marked(1),
                                        lettering = 21,
                                    )
                                    Spacer(Modifier.weight(1f))
                                    ThemeIllustration(
                                        banner,
                                        Modifier.sizeIn(maxWidth = 110.dp, maxHeight = 54.dp),
                                    )
                                }
                            }
                            if (
                                theme.style.layout == "grid" &&
                                    this@BoxWithConstraints.maxWidth >= 328.dp &&
                                    LocalDensity.current.fontScale < 1.12f
                            ) {
                                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                    InstrumentTile(first, null, true, Modifier.weight(1f))
                                    InstrumentTile(
                                        second,
                                        null,
                                        true,
                                        Modifier.weight(1f),
                                        sticker = 1,
                                    )
                                }
                            } else ServerTile(first, null)
                        }
                    1 ->
                        Tile {
                            Column(
                                Modifier.padding(16.dp),
                                verticalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Label("名称", 13, p.muted, modifier = Modifier.weight(1f))
                                    resources.values.forEach { title ->
                                        Box(
                                            Modifier.width(53.dp),
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            Label(title, 13, p.muted)
                                        }
                                    }
                                }
                                listOf(first, second).forEach { server ->
                                    Row(
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Label(
                                            server.str("name").take(2),
                                            15,
                                            p.text,
                                            semi,
                                            Modifier.weight(1f),
                                        )
                                        resources.keys.forEach { key ->
                                            val number = server.getDouble(key)
                                            val bg =
                                                if (theme.style.comparison == "heat")
                                                    heat(number).copy(.24f)
                                                else Color.Transparent
                                            Column(
                                                Modifier.width(53.dp)
                                                    .heightIn(min = 34.dp)
                                                    .background(bg, RoundedCornerShape(8.dp)),
                                                verticalArrangement = Arrangement.Center,
                                                horizontalAlignment = Alignment.CenterHorizontally,
                                            ) {
                                                Label(percent(number), 15, p.text, medium)
                                                if (theme.style.comparison == "bars") Meter(number)
                                            }
                                        }
                                    }
                                    if (server === first) Rule()
                                }
                            }
                        }
                    else ->
                        Tile {
                            Column(Modifier.padding(16.dp)) {
                                Row {
                                    resources.values.forEachIndexed { index, text ->
                                        Row(
                                            Modifier.weight(1f),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                                        ) {
                                            Mark(index, p.lines[index])
                                            Label(text, 14, p.text, semi)
                                        }
                                    }
                                }
                                Spacer(Modifier.height(10.dp))
                                Spark(
                                    listOf(
                                            listOf(20, 18, 35, 22, 21, 47, 32, 30, 36, 57, 75, 71),
                                            listOf(45, 48, 52, 66, 68, 62, 75, 69, 63, 60, 61, 65),
                                            listOf(25, 26, 25, 30, 30, 33, 35, 34, 33, 37, 38, 38),
                                        )
                                        .map { it.map(Int::toDouble) },
                                    p.lines,
                                    100,
                                    100.0,
                                    0.0,
                                )
                            }
                        }
                }
            }
        }
    }
}
