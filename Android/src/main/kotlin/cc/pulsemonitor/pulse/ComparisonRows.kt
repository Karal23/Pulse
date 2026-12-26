package cc.pulsemonitor.pulse

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import kotlin.math.*

internal fun heat(number: Double): Color {
    val stops =
        listOf(
            Color(0xFF29CE81),
            Color(0xFF42D76E),
            Color(0xFFCCDC36),
            Color(0xFFE2902E),
            Color(0xFFFF4357),
        )
    val n = (number / 25.0).toFloat().coerceIn(0f, 4f)
    val i = min(n.toInt(), 3)
    return lerp(stops[i], stops[i + 1], n - i)
}

@Composable
internal fun ComparisonRows(
    section: String,
    columns: Map<String, String>,
    nodes: List<RowData>,
    now: Double?,
    by: String,
    sort: (String) -> Unit,
    open: (RowData) -> Unit,
) {
    val p = ink
    val resource = section == "resources"
    val style = LocalLayout.current.style.comparison
    val tariff = section == "plans" && "used" in columns
    val network = section == "network"
    val stacked = LocalDensity.current.fontScale > 1.18f
    val large = LocalDensity.current.fontScale > 1.06f
    var more by rememberSaveable { mutableStateOf(false) }
    val nameWeight =
        when {
            resource -> 2.55f
            tariff -> 1.6f
            network -> 1.38f
            else -> 1.8f
        }
    val space = if (network || tariff) 10.dp else 6.dp
    val maximums =
        remember(nodes, columns, now) {
            columns.keys.associateWith { key ->
                nodes.mapNotNull { it.measure(key, now) }.maxOrNull() ?: 0.0
            }
        }
    val totals =
        remember(nodes, network) {
            if (!network) emptyMap()
            else
                directions.keys.associateWith { key ->
                    nodes.sumOf { it.measure(key, now) ?: 0.0 }
                }
        }
    val headers =
        if (tariff && "days" in columns)
            linkedMapOf("name" to "名称", "days" to "到期", "used" to "已用", "remaining" to "剩余")
        else mapOf("name" to "名称") + columns
    if (stacked) {
        var menu by remember { mutableStateOf(false) }
        Box {
            Row(
                Modifier.press { menu = true }.padding(vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Symbol("transfer", 17, p.accent)
                Label(if (by in columns) " 按" + columns[by] + "排序" else " 排序", 15, p.accent)
            }
            Dropdown(menu, { menu = false }, listOf("恢复默认排序") + columns.values.map { "按$it 排序" }) {
                sort(if (it == 0) "name" else columns.keys.elementAt(it - 1))
            }
        }
    } else {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 49.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(space),
        ) {
            headers.forEach { (key, title) ->
                val on = by == key
                val name = key == "name"
                val weight =
                    when {
                        name && tariff && "days" in columns -> .85f
                        key == "days" && tariff -> .62f
                        name -> nameWeight
                        else -> 1f
                    }
                Box(
                    Modifier.weight(weight)
                        .heightIn(min = 44.dp)
                        .semantics { selected = on }
                        .press { sort(key) },
                    contentAlignment =
                        if (name) Alignment.CenterStart
                        else if (tariff) Alignment.CenterEnd else Alignment.Center,
                ) {
                    Row(
                        Modifier.background(
                                if (on) p.accent.copy(.10f) else Color.Transparent,
                                capsule,
                            )
                            .padding(vertical = 4.dp, horizontal = if (on) 3.dp else 0.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Label(
                            title,
                            if (large || on && title.length >= 3) 12 else 13,
                            if (on) p.accent else p.muted,
                            medium,
                        )
                        if (on)
                            Symbol(
                                if (by == "remaining" || by == "days") "upSmall" else "downSmall",
                                12,
                                p.accent,
                            )
                        if (name && by.isNotEmpty()) Symbol("renew", 14, p.muted)
                    }
                }
            }
        }
    }
    nodes.take(if (more) Int.MAX_VALUE else 10).forEach { row ->
        key(row.str("id")) {
            Rule()
            val action = Modifier.fillMaxWidth().press { open(row) }
            if (stacked) {
                Column(
                    action.padding(vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    ServerLabel(row, true)
                    for ((field, label) in columns) {
                        FlowRow(
                            Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Label(label, 14, p.muted)
                            val share = rateShare(row.measure(field, now), totals[field])
                            val value =
                                row.formatted(field, now) +
                                    (if (share == null) "" else " · " + percent(share, 1))
                            Label(
                                value,
                                14,
                                if (field == "days") row.expiryInk(p)
                                else if (field == "remaining") row.balanceInk(p) else p.text,
                                medium,
                            )
                        }
                        if (field in resources) Meter(row.measure(field, now))
                    }
                    if (tariff && row.has("percent")) Meter(row.num("percent"))
                }
            } else if (tariff) {
                PlanRow(row, now, action)
            } else {
                Row(
                    action.heightIn(min = 52.dp).padding(vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(space),
                ) {
                    Box(Modifier.weight(nameWeight)) { ServerLabel(row, resource) }
                    for (field in columns.keys) {
                        val value = row.measure(field, now)
                        val maximum = maximums.getValue(field)
                        val share = rateShare(value, totals[field])
                        val tint = if (field == "up") p.indigo else p.accent
                        val shade =
                            when {
                                resource && value != null && style == "heat" ->
                                    heat(value).copy(if (p.dark) .31f else .25f)
                                share != null ->
                                    tint.copy(.045f + min(100.0, share).toFloat() * .0026f)
                                else -> Color.Transparent
                            }
                        val color =
                            when {
                                field == "days" -> row.expiryInk(p)
                                value == null -> p.muted
                                else -> p.text
                            }
                        Column(
                            Modifier.weight(1f)
                                .heightIn(min = if (network) 43.dp else 34.dp)
                                .background(shade, RoundedCornerShape(8.dp))
                                .padding(horizontal = if (network) 5.dp else 0.dp),
                            verticalArrangement = Arrangement.Center,
                            horizontalAlignment =
                                if (resource) Alignment.CenterHorizontally else Alignment.End,
                        ) {
                            Label(
                                row.formatted(field, now),
                                if (resource) 15 else if (network && !large) 14 else 13,
                                color,
                                medium,
                                maxLines = 2,
                                align = if (resource) TextAlign.Center else TextAlign.End,
                            )
                            if (resource && style == "bars") {
                                Spacer(Modifier.height(3.dp))
                                Meter(value)
                            } else if (share != null)
                                Label(percent(share, 1), 12, p.text.copy(.68f))
                            else if (
                                !resource &&
                                    !network &&
                                    value != null &&
                                    maximum > 0 &&
                                    field != "days"
                            ) {
                                Spacer(Modifier.height(4.dp))
                                if (field in listOf("swap", "utilization")) Meter(value)
                                else
                                    Box(
                                        Modifier.fillMaxWidth()
                                            .height(4.dp)
                                            .background(p.stroke, capsule)
                                    ) {
                                        Box(
                                            Modifier.fillMaxWidth(
                                                    (value / maximum).toFloat().coerceIn(0f, 1f)
                                                )
                                                .fillMaxHeight()
                                                .background(tint.copy(.62f), capsule)
                                        )
                                    }
                            }
                        }
                    }
                }
            }
        }
    }
    if (nodes.size > 10) {
        Rule()
        Label(
            if (more) "收起" else "展开全部 ${nodes.size} 台",
            15,
            p.accent,
            medium,
            Modifier.fillMaxWidth().press { more = !more }.padding(vertical = 13.dp),
            align = TextAlign.Center,
        )
    }
}

internal fun rateShare(value: Double?, total: Double?): Double? =
    if (value == null || total == null || total <= 0) null else value * 100 / total

@Composable
private fun ServerLabel(row: RowData, status: Boolean) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (status && (!row.flag("online") || row.flag("alert") || row.rising()))
            StatusMark(row, 14)
        Label(row.str("name"), 15, ink.text, semi, maxLines = 2)
    }
}

@Composable
private fun PlanRow(row: RowData, now: Double?, modifier: Modifier) {
    val p = ink
    val small = LocalDensity.current.fontScale > 1.06f
    Row(
        modifier.heightIn(min = 52.dp).padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            ServerLabel(row, false)
            if (row.flag("expiry"))
                Label(row.formatted("days", now), 13, row.expiryInk(p), maxLines = 2)
        }
        Column(Modifier.fillMaxWidth(.54f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (field in listOf("used", "remaining")) {
                    val color =
                        when {
                            !row.has(field) -> p.muted
                            field == "remaining" -> row.balanceInk(p)
                            else -> p.text
                        }
                    Label(
                        row.formatted(field, now),
                        if (small) 13 else 15,
                        color,
                        medium,
                        Modifier.weight(1f),
                        maxLines = 2,
                        align = TextAlign.End,
                    )
                }
            }
            if (row.has("percent")) Meter(row.num("percent"), 5)
        }
    }
}
