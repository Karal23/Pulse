package cc.pulsemonitor.pulse

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import org.json.JSONArray

@Composable
internal fun FormTitle(text: String) {
    Label(text, 15, ink.muted, semi, Modifier.padding(start = 16.dp, top = 8.dp), maxLines = 2)
}

@Composable
internal fun DeleteServer(
    model: PulseModel,
    server: RowData,
    dismiss: () -> Unit,
    confirm: (String) -> Unit,
) {
    val draft = remember(server) { Draft(RowData()) }
    AlertDialog(
        onDismissRequest = { if (!model.busy) dismiss() },
        title = { Label("删除服务器？", 19, weight = semi) },
        text = {
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                val title = model.selected?.str("title").orEmpty()
                Label(
                    "$title · ${server.str("name")}",
                    16,
                    weight = medium,
                    maxLines = Int.MAX_VALUE,
                )
                Label("可能同时删除历史记录，无法撤销。", 16, maxLines = 5)
                if (model.selected?.str("backend") in listOf("komari", "lite"))
                    Tile { draft.Input("code", "两步验证码", "如需", KeyboardType.Password) }
            }
        },
        dismissButton = { TextButton(dismiss, enabled = !model.busy) { Text("取消") } },
        confirmButton = {
            TextButton({ confirm(draft["code"]) }, enabled = !model.busy) {
                if (model.busy) CircularProgressIndicator(Modifier.size(20.dp), color = ink.danger)
                else Text("删除", color = ink.danger)
            }
        },
    )
}

@Composable
internal fun AccessSummary(site: RowData) {
    FormTitle("访问保护")
    Tile {
        for ((field, title) in
            listOf(
                "appPasswordEnabled" to "只读 App 口令",
                "verification" to "访问验证",
                "loginVerification" to "登录验证",
            )) {
            if (field != "appPasswordEnabled") Rule(18)
            FormRow(title) {
                Spacer(Modifier.weight(1f))
                Label(if (site.flag(field)) "已启用" else "未启用", 16, ink.muted)
            }
        }
    }
}

private fun Draft.numbers(field: String): Set<Int> {
    val array = JSONArray(this[field])
    return List(array.length()) { array.getInt(it) }.toSet()
}

@Composable
internal fun Draft.AssignmentFields(original: RowData) {
    val tasks = original.rows("tasks")
    val selected = numbers("selection")
    FormTitle(original.str("name") + " · 已选 ${selected.size} 项")
    if (tasks.isEmpty()) {
        Label(
            "面板还没有探测任务",
            16,
            ink.muted,
            modifier = Modifier.fillMaxWidth().padding(18.dp),
            align = TextAlign.Center,
        )
    } else
        Tile {
            tasks.forEachIndexed { index, task ->
                val id = task.getInt("id")
                val name = task.str("name")
                if (index > 0) Rule(18)
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Label(name, 16, ink.text, medium, maxLines = 2)
                        Label(
                            task.str("kind") + " · 每 " + task.str("interval") + " 秒",
                            14,
                            ink.muted,
                        )
                    }
                    PulseToggle(id in selected, ink.accent, name) { enabled ->
                        val next = if (enabled) selected + id else selected - id
                        this@AssignmentFields["selection"] = JSONArray(next.sorted()).toString()
                    }
                }
            }
        }
}

@Composable
internal fun Draft.ReportingFields(original: RowData) {
    Tile {
        Choice(
            "collectInterval",
            "采集间隔",
            listOf(0, 1, 2, 5, 10).associate {
                it.toString() to if (it == 0) "跟随上报" else "$it 秒"
            },
        )
        Rule(18)
        Choice("connection", "连接方式", mapOf("auto" to "自动", "http" to "仅 HTTP"))
        Rule(18)
        Choice(
            "reportInterval",
            "HTTP 上报",
            listOf(30, 60, 120, 180).associate { it.toString() to "$it 秒" },
        )
        if (this@ReportingFields["connection"] == "auto") {
            Rule(18)
            Choice("socketInterval", "WSS 上报", (1..5).associate { it.toString() to "$it 秒" })
        }
        Rule(18)
        Choice("pingMode", "探测方式", mapOf("tcp" to "TCP", "icmp" to "ICMP"))
    }
    FormTitle("探测地址")
    Tile {
        original.rows("probes").forEachIndexed { index, probe ->
            if (index > 0) Rule(18)
            Input("address." + probe.str("id"), probe.str("title"), "跟随站点", KeyboardType.Ascii)
        }
    }
    Label(
        "留空使用站点配置，填 0 停用该线路。",
        13,
        ink.muted,
        modifier = Modifier.padding(horizontal = 16.dp),
        maxLines = 2,
    )
}

@Composable
internal fun Draft.SiteFields(page: Int, site: RowData, servers: List<RowData>) {
    when (page) {
        1 -> {
            Tile {
                SwitchField("discovery", "自动发现服务器")
                Rule(18)
                Choice(
                    "historyPoints",
                    "长期历史采样点",
                    listOf(60, 120, 180, 240).associate { it.toString() to it.toString() },
                )
                Rule(18)
                Input("timeout", "网页超时（分钟）", "0", KeyboardType.Number)
            }
            Tile { SwitchField("sockets", "WSS 上报") }
            if (this["sockets"].toBoolean()) HourGrid()
        }
        2 ->
            site.rows("probes").forEach { probe ->
                val id = probe.str("id")
                FormTitle(probe.str("title"))
                Tile {
                    Input("label.$id", "名称", probe.str("title"))
                    Rule(18)
                    Input("address.$id", "地址", "域名或 IP", KeyboardType.Ascii)
                }
            }
        3 -> AlertFields(servers)
    }
}

@Composable
private fun Draft.HourGrid() {
    val selected = numbers("hours")
    val p = ink
    fun update(values: Set<Int>) {
        this["hours"] = JSONArray(values.sorted()).toString()
    }
    Tile {
        Row(
            Modifier.padding(start = 18.dp, end = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Label("上报时段 · 北京时间", 15, p.text, medium, Modifier.weight(1f))
            Label(
                if (selected.size == 24) "全部取消" else "选择全天",
                15,
                p.accent,
                medium,
                Modifier.press { update(if (selected.size == 24) emptySet() else (0..23).toSet()) }
                    .padding(12.dp),
            )
        }
        Column(
            Modifier.padding(horizontal = 12.dp).padding(bottom = 12.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            repeat(4) { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    repeat(6) { column ->
                        val local = row * 6 + column
                        val utc = (local + 16) % 24
                        val checked = utc in selected
                        val paint = if (checked) p.accent else p.muted
                        val label = local.toString().padStart(2, '0')
                        Box(
                            Modifier.weight(1f)
                                .height(44.dp)
                                .clip(RoundedCornerShape(13.dp))
                                .background(paint.copy(if (checked) .15f else .07f))
                                .semantics {
                                    contentDescription = "${local}时至${local + 1}时"
                                    this.selected = checked
                                }
                                .press { update(if (checked) selected - utc else selected + utc) },
                            contentAlignment = Alignment.Center,
                        ) {
                            Label(label, 16, paint, if (checked) semi else medium)
                        }
                    }
                }
            }
        }
    }
}
