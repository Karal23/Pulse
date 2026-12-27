package cc.pulsemonitor.pulse

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*

@Composable
private fun SelectStyle(
    title: String,
    value: String,
    vararg choices: Pair<String, String>,
    set: (String) -> Unit,
) {
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Label(title, 16, ink.text)
        Box(Modifier.weight(1f)) {
            Segments(choices.map { it.second }, choices.indexOfFirst { it.first == value }) {
                set(choices[it].first)
            }
        }
    }
}

@Composable
private fun ReadingMenu(
    title: String,
    options: Map<String, String>,
    chosen: List<String>,
    summary: String,
    count: IntRange,
    changed: (List<String>) -> Unit,
) {
    val p = ink
    var open by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 40.dp).press { open = true },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Label(title, 16, p.text, modifier = Modifier.weight(1f))
            Label(summary, 15, p.accent)
            Symbol("downSmall", 16, p.accent)
        }
        DropdownMenu(
            open,
            { open = false },
            shape = RoundedCornerShape(20.dp),
            containerColor = p.card,
            modifier = Modifier.widthIn(min = 184.dp),
        ) {
            if (count.first == 1)
                Label(
                    "依次选择 1 至 3 项",
                    13,
                    p.muted,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                )
            for ((key, name) in options) {
                val on = key in chosen
                val next = if (on) chosen - key else chosen + key
                val enabled = next.size in count
                DropdownMenuItem(
                    text = { Label(name, color = if (enabled) p.text else p.hint) },
                    leadingIcon = {
                        if (on) Symbol("check", 17, p.accent) else Spacer(Modifier.size(17.dp))
                    },
                    onClick = { changed(next) },
                    modifier = Modifier.semantics { selected = on },
                    enabled = enabled,
                )
            }
        }
    }
}

@Composable
internal fun ThemeControls(style: ThemeDesign, tab: Int, changed: (ThemeDesign) -> Unit) {
    Tile {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (tab) {
                0 -> {
                    SelectStyle("排列", style.layout, "list" to "单列", "grid" to "双列") {
                        changed(style.copy(layout = it))
                    }
                    SelectStyle(
                        "读数",
                        style.gauge,
                        "meter" to "比例条",
                        "ring" to "圆环",
                        "value" to "数字",
                    ) {
                        changed(style.copy(gauge = it))
                    }
                    Rule()
                    ReadingMenu(
                        "主指标",
                        cardNames,
                        style.metrics,
                        style.metrics.joinToString(" · ") { cardMetrics.getValue(it) },
                        1..3,
                    ) {
                        changed(style.copy(metrics = it))
                    }
                    val labels = mapOf("speed" to "网速", "lines" to "线路", "plan" to "套餐")
                    ReadingMenu(
                        "附加行",
                        cardRows,
                        style.rows,
                        style.rows.joinToString(" · ") { labels.getValue(it) }.ifEmpty { "隐藏" },
                        0..3,
                    ) {
                        changed(style.copy(rows = it))
                    }
                }
                1 ->
                    SelectStyle(
                        "资源",
                        style.comparison,
                        "heat" to "热力",
                        "bars" to "横条",
                        "numbers" to "数字",
                    ) {
                        changed(style.copy(comparison = it))
                    }
                2 ->
                    SelectStyle(
                        "趋势",
                        style.history,
                        "line" to "折线",
                        "area" to "面积",
                        "step" to "阶梯",
                    ) {
                        changed(style.copy(history = it))
                    }
            }
        }
    }
}

@Composable
internal fun MaterialControls(style: ThemeDesign, changed: (ThemeDesign) -> Unit) {
    Tile {
        Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            SelectStyle("卡片", style.surface, "plain" to "纯色", "tinted" to "微染", "outline" to "描边") {
                changed(style.copy(surface = it))
            }
            val skin = style.skin
            if (skin == null) {
                SelectStyle(
                    "背景",
                    style.backdrop,
                    "glow" to "柔光",
                    "flat" to "纯色",
                    "aurora" to "极光",
                ) {
                    changed(style.copy(backdrop = it))
                }
            } else {
                fun edit(next: ThemeSkin) = changed(style.copy(skin = next))
                SelectStyle(
                    "标题",
                    skin.font,
                    "system" to "系统",
                    "rounded" to "圆体",
                    "serif" to "衬线",
                    "handwritten" to "手写",
                ) {
                    edit(skin.copy(font = it))
                }
                if (skin.banner != null || skin.offline != null || skin.badge != null) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Label("插画与装饰", modifier = Modifier.weight(1f))
                        Switch(skin.illustrations, { edit(skin.copy(illustrations = it)) })
                    }
                }
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Label("边线")
                    Slider(
                        value = skin.border.toFloat(),
                        valueRange = 0f..3f,
                        steps = 29,
                        modifier = Modifier.weight(1f).semantics { contentDescription = "边线" },
                        onValueChange = {
                            edit(skin.copy(border = (it * 10 + .5f).toInt() / 10.0))
                        },
                    )
                    Label(decimal(skin.border, 1))
                }
            }
        }
    }
}
