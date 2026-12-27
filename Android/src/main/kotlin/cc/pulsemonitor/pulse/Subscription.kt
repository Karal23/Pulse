package cc.pulsemonitor.pulse

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.*

private val billingTerms =
    mapOf(
        "month" to "月",
        "monthly" to "月",
        "quarter" to "季",
        "quarterly" to "季",
        "half_year" to "半年",
        "semiannual" to "半年",
        "year" to "年",
        "yearly" to "年",
        "two_years" to "2 年",
        "biennial" to "2 年",
        "three_years" to "3 年",
        "triennial" to "3 年",
        "four_years" to "4 年",
        "five_years" to "5 年",
        "once" to "一次性",
    )
private val methods =
    mapOf(
        "total" to "上传与下载之和",
        "dl" to "仅下载",
        "ul" to "仅上传",
        "max" to "上传与下载取较大值",
        "min" to "上传与下载取较小值",
    )
private val cycles =
    mapOf("agent" to "探针累计", "monthly" to "按月重置", "fixed_days" to "固定天数", "manual" to "手动重置", "rule" to "面板周期流量规则")

private fun RowData.terms(): List<Pair<String, String?>> = buildList {
    if (flag("traffic") && has("limit")) {
        if (str("cycleMode") != "rule") add("计量方式" to methods[str("method")])
        if (!has("resetAt") && optInt("reset", 0) > 0) add("流量重置" to "每月 ${optInt("reset")} 日")
        if (has("alertPercent"))
            add("用量提醒" to if (num("alertPercent") == 0.0) "未开启" else percent(num("alertPercent")))
    }
    if (has("bandwidth")) add("带宽" to str("bandwidth"))
    if (has("resetAt")) add("下次重置" to timeText(num("resetAt"), "yyyy/M/d HH:mm"))
    if (has("expiresAt")) add("到期时刻" to timeText(num("expiresAt"), "yyyy/M/d HH:mm:ss"))
    if (has("residual")) add("剩余价值" to str("residual"))
    if (flag("traffic")) {
        cycles[str("cycleMode")]?.let {
            add("流量周期" to it + if (flag("calibrated")) " · 已校准" else "")
        }
        for ((field, title) in mapOf("periodStart" to "本期开始", "periodEnd" to "本期结束")) {
            if (has(field)) add(title to timeText(num(field), "yyyy/M/d HH:mm"))
        }
    }
    if (has("price")) {
        val price = str("price")
        val code = str("cycle")
        val term = billingTerms[code] ?: code.takeIf { it.endsWith("天") || it.endsWith("个月") }
        val fee =
            if (price.toDoubleOrNull() == null) price
            else str("currency") + price + term?.let { " / $it" }.orEmpty()
        add("费用" to fee)
    }
    if (has("renews") && (has("price") || has("days")))
        add("自动续费" to if (flag("renews")) "已开启" else "未开启")
}

@Composable
internal fun Subscription(node: RowData, expanded: Boolean, toggle: () -> Unit) {
    val p = ink
    val terms = remember(node) { node.terms() }
    val period = if (node.str("kind") == "CF-Server-Monitor") "本月" else "本期"
    val stacked = LocalDensity.current.fontScale > 1.18f
    Tile(radius = 25) {
        Column(
            Modifier.padding(horizontal = 16.dp).padding(top = 7.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(11.dp),
        ) {
            Row(
                Modifier.fillMaxWidth().heightIn(min = 44.dp).press(terms.isNotEmpty(), toggle),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                Symbol("calendar", 19, p.accent)
                Label("流量与续费", 17, p.text, semi, Modifier.marked(), lettering = 19)
                Spacer(Modifier.weight(1f))
                if (terms.isNotEmpty())
                    Symbol(if (expanded) "upSmall" else "downSmall", 16, p.muted)
            }
            if (node.has("limit")) {
                FlowRow(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    itemVerticalAlignment = Alignment.CenterVertically,
                ) {
                    Label(node.balance(), 20, node.balanceInk(p), semi)
                    Label("共 " + node.traffic("limit"), 15, p.muted)
                }
                node.num("percent")?.let { used ->
                    Meter(used, 8)
                    FlowRow(
                        Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Label("已用 " + node.traffic("used"), 13, p.text, medium)
                        Label(percent(used, 1), 13, node.balanceInk(p), medium)
                    }
                }
            }
            if (
                node.flag("traffic") && (node.has("net_rx_monthly") || node.has("net_tx_monthly"))
            ) {
                FlowRow(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalArrangement = Arrangement.spacedBy(7.dp),
                    maxItemsInEachRow = if (stacked) 1 else 2,
                ) {
                    for ((key, label) in metrics.getValue("monthly")) {
                        if (node.has(key))
                            Column(
                                Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(3.dp),
                            ) {
                                Label(period + label, 13, p.muted)
                                Label(node.traffic(key), 17, p.text, medium)
                            }
                    }
                }
            }
            if (node.has("countdown")) {
                Rule()
                FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Label("到期时间", 15, p.text, medium)
                    Label(node.str("countdown"), 15, node.expiryInk(p), medium)
                }
            }
            AnimatedVisibility(expanded && terms.isNotEmpty()) { Column { Fields(terms) } }
        }
    }
}
