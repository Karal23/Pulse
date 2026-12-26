package cc.pulsemonitor.pulse

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import java.util.UUID
import org.json.JSONArray

private val ruleMetrics =
    linkedMapOf(
        "cpu" to "CPU",
        "ram" to "内存",
        "disk" to "磁盘",
        "netIn" to "下载",
        "netOut" to "上传",
        "tcpConn" to "TCP 连接",
        "udpConn" to "UDP 连接",
    )

private fun scale(metric: String) =
    when (metric) {
        "netIn",
        "netOut" -> "Mbps"
        "tcpConn",
        "udpConn" -> "个"
        else -> "%"
    }

private fun newRule() =
    RowData().apply {
        put("id", UUID.randomUUID().toString())
        put("name", "")
        put("metric", "cpu")
        put("threshold", "80")
        put("servers", JSONArray())
        put("intervalMinutes", "5")
        put("mode", "average")
    }

@Composable
internal fun Draft.AlertFields(servers: List<RowData>) {
    val p = ink
    Tile {
        FormRow("通知渠道") {
            Spacer(Modifier.weight(1f))
            Label(this@AlertFields["notificationChannel"], 16, p.muted)
        }
        Rule(18)
        Choice(
            "offlineMinutes",
            "离线提醒",
            mapOf("0" to "关闭") + (2..30).associate { it.toString() to "$it 分钟后" },
        )
        Rule(18)
        Choice(
            "trafficAlert",
            "流量提醒",
            mapOf("0" to "关闭") + (1..100).associate { it.toString() to "$it%" },
        )
    }
    FormTitle("到期提醒")
    val zones =
        remember(this) { setOf("Asia/Shanghai", "UTC", this["timezone"]).associateWith { it } }
    Tile {
        Input("expiryReminder", "提前天数", "0", KeyboardType.Number)
        Rule(18)
        Choice(
            "reminderHour",
            "提醒时间",
            (0..23).associate {
                it.toString() to (it.toString().padStart(2, '0') + ":00")
            },
        )
        Rule(18)
        Choice("timezone", "时区", zones)
    }
    FormTitle("资源提醒")
    val encoded = this["rules"]
    val rules =
        remember(encoded) {
            val array = JSONArray(encoded)
            List(array.length()) { array.getJSONObject(it) }
        }
    var editing by remember { mutableStateOf<RowData?>(null) }
    Tile {
        rules.forEachIndexed { index, rule ->
            if (index > 0) Rule(18)
            val metric = rule.str("metric")
            val targets = rule.labels("servers")
            val scope = if (targets.isEmpty()) "全部服务器" else "${targets.size} 台"
            Row(
                Modifier.fillMaxWidth()
                    .press { editing = rule }
                    .padding(horizontal = 18.dp, vertical = 13.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Label(rule.str("name"), 17, p.text, medium)
                    Label(
                        "${ruleMetrics[metric] ?: metric} > ${rule.str("threshold")}${scale(metric)} · $scope",
                        14,
                        p.muted,
                    )
                }
                Symbol("chevron", 16, p.hint)
            }
        }
        if (rules.size < 20) {
            if (rules.isNotEmpty()) Rule(18)
            Row(
                Modifier.fillMaxWidth().press { editing = newRule() }.padding(17.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Symbol("plus", 18, p.accent)
                Label("添加规则", 16, p.accent, medium)
            }
        }
    }
    editing?.let { rule ->
        val index = rules.indexOfFirst { it.str("id") == rule.str("id") }
        RuleEditor(rule, servers, index >= 0, { editing = null }) { replacement ->
            val next = rules.toMutableList()
            when {
                replacement == null -> next.removeAt(index)
                index < 0 -> next.add(replacement)
                else -> next[index] = replacement
            }
            this["rules"] = JSONArray(next).toString()
            editing = null
        }
    }
}

@Composable
private fun RuleEditor(
    original: RowData,
    servers: List<RowData>,
    existing: Boolean,
    dismiss: () -> Unit,
    commit: (RowData?) -> Unit,
) {
    val p = ink
    val draft = remember(original) { Draft(original) }
    val metric = draft["metric"]
    val unit = scale(metric)
    val limit =
        when (unit) {
            "%" -> 100
            "Mbps" -> 100000
            else -> 10000000
        }
    val threshold = draft["threshold"].toDoubleOrNull()
    val allowed =
        threshold != null &&
            threshold > 0 &&
            threshold <= limit &&
            (unit != "个" || threshold % 1.0 == 0.0)
    val valid = draft["name"].isNotBlank() && draft["name"].length <= 80 && allowed
    val targets =
        remember(draft["servers"]) {
            val values = JSONArray(draft["servers"])
            List(values.length()) { values.getString(it) }
        }
    Dialog(
        onDismissRequest = dismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Surface(
            Modifier.widthIn(max = 560.dp).padding(14.dp).fillMaxWidth().imePadding(),
            color = p.page,
            shape = RoundedCornerShape(30.dp),
        ) {
            Column(Modifier.padding(14.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.padding(bottom = 12.dp),
                ) {
                    Box(Modifier.glass()) { PanelButton("close", "取消编辑规则", action = dismiss) }
                    Label("资源提醒", 17, p.text, semi, Modifier.weight(1f), align = TextAlign.Center)
                    Box(
                        Modifier.size(46.dp)
                            .background(if (valid) p.accent else p.stroke, capsule)
                            .semantics { contentDescription = "完成规则" }
                            .press(valid) {
                                val result = RowData(original.toString())
                                draft.fields.forEach { (key, value) ->
                                    if (key != "servers") result.put(key, value)
                                }
                                result.put("servers", JSONArray(targets))
                                commit(result)
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Symbol("check", 22, if (valid) p.page else p.hint)
                    }
                }
                LazyColumn(Modifier.weight(1f, fill = false)) {
                    item {
                        with(draft) {
                            Tile {
                                Input("name", "规则名称", "必填")
                                Rule(18)
                                Choice("metric", "指标", ruleMetrics)
                                Rule(18)
                                Input("threshold", "阈值（$unit）", "1–$limit", KeyboardType.Decimal)
                                if (!allowed)
                                    Label(
                                        "请输入大于零且不超过 $limit $unit 的${if(unit == "个") "整数" else "数值"}。",
                                        13,
                                        p.danger,
                                        modifier =
                                            Modifier.padding(horizontal = 18.dp)
                                                .padding(bottom = 9.dp),
                                        maxLines = 2,
                                    )
                                Rule(18)
                                Choice(
                                    "intervalMinutes",
                                    "观察时长",
                                    (5..10).associate { it.toString() to "$it 分钟" },
                                )
                                Rule(18)
                                Choice(
                                    "mode",
                                    "触发方式",
                                    mapOf("average" to "平均超过", "continuous" to "持续超过"),
                                )
                            }
                        }
                        Spacer(Modifier.height(12.dp))
                        FormTitle(if (targets.isEmpty()) "全部服务器" else "限定服务器 · ${targets.size} 台")
                        Spacer(Modifier.height(10.dp))
                    }
                    items(servers, key = { it.str("id") }) { server ->
                        val id = server.str("id")
                        val name = server.str("name")
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 3.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Label(name, 16, p.text, modifier = Modifier.weight(1f))
                            PulseToggle(id in targets, p.accent, name) { on ->
                                draft["servers"] =
                                    JSONArray(if (on) targets + id else targets - id).toString()
                            }
                        }
                    }
                    if (existing)
                        item {
                            Label(
                                "移除规则",
                                16,
                                p.danger,
                                medium,
                                Modifier.fillMaxWidth().press { commit(null) }.padding(16.dp),
                                align = TextAlign.Center,
                            )
                        }
                }
            }
        }
    }
}
