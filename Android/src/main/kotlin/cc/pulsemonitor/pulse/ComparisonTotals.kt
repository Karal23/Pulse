package cc.pulsemonitor.pulse

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import kotlin.math.*

internal fun capacityLabel(key: String, amount: Double?): String =
    if (amount == null || amount <= 0.0) "—"
    else if (key == "cpu") decimal(amount, 0) + " 核" else bytes(amount * 1048576)

internal fun capacityKey(key: String) =
    when (key) {
        "cpu" -> "cpu_cores"
        "memory" -> "ram_total"
        else -> "disk_total"
    }

@Composable
internal fun ResourceTotals(nodes: List<RowData>, snapshot: RowData?, sort: (String) -> Unit) {
    val p = ink
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement =
            Arrangement.spacedBy(if (LocalDensity.current.fontScale > 1.14f) 9.dp else 16.dp),
    ) {
        for ((key, title) in resources) {
            val weights =
                nodes
                    .filter { it.flag("online") && it.has(key) }
                    .mapNotNull { row ->
                        row.num(capacityKey(key))?.let { it to row.optDouble(key) }
                    }
            val capacity = snapshot?.num(key + "Total") ?: weights.sumOf { it.first }
            val ratio =
                snapshot?.num(key)
                    ?: if (capacity == 0.0) null
                    else weights.sumOf { it.first * it.second } / capacity
            Column(
                Modifier.weight(1f).press { sort(key) },
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Label(title, 15, p.muted, medium)
                    Symbol("chevron", 14, p.hint)
                }
                Label(
                    percent(ratio, 1),
                    if (LocalDensity.current.fontScale > 1.14f) 18 else 22,
                    p.text,
                    bold,
                )
                Meter(ratio, 6)
                Label(
                    "共 " + capacityLabel(key, capacity),
                    12,
                    p.muted,
                    modifier = Modifier.padding(top = 2.dp),
                    maxLines = 2,
                )
            }
        }
    }
}

@Composable
internal fun PlanTotals(nodes: List<RowData>, snapshot: RowData?) {
    val p = ink
    val measured = nodes.filter { it.has("remaining") && it.has("used") && it.has("limit") }
    val base = snapshot?.optInt("base") ?: nodes.first().optInt("base", 1024)
    val used = snapshot?.num("used") ?: measured.sumOf { it.optDouble("used") }
    val limit = snapshot?.num("capacity") ?: measured.sumOf { it.optDouble("limit") }
    val remaining = snapshot?.num("remaining") ?: measured.sumOf { it.optDouble("remaining") }
    val count = nodes.count { it.has("limit") }
    val stacked = LocalDensity.current.fontScale > 1.18f
    if (limit > 0.0) {
        val facts =
            listOf(
                "计量已用" to used,
                "剩余流量" to remaining,
                (if (count == measured.size) "总限额" else "计入限额") to limit,
            )
        if (stacked) {
            facts.forEach { (title, value) ->
                Row(
                    Modifier.padding(vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Label(title, 15, p.muted, modifier = Modifier.weight(1f))
                    Label(bytes(value, base), 17, p.text, semi)
                }
            }
        } else {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                facts.forEach { (title, value) ->
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Label(title, 14, p.muted)
                        val text = bytes(value, base)
                        Label(text, if (text.length > 7) 16 else 19, p.text, semi, maxLines = 2)
                    }
                }
            }
        }
        Spacer(Modifier.height(10.dp))
        Meter(100 * (1 - remaining / limit), 6)
        Spacer(Modifier.height(11.dp))
    } else if (count > 0) Label("缺少流量读数", 15, p.muted)
    if (nodes.any { it.flag("expiry") })
        FlowRow(
            Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            val due = nodes.count { it.has("days") && it.optInt("days") in 0..7 }
            val expired = nodes.count { it.optInt("days", 0) < 0 }
            for ((title, n) in
                listOf(
                    "7 天内到期" to due,
                    "已过期" to expired,
                    "未设日期" to nodes.count { it.flag("expiry") && !it.has("days") },
                )) {
                Row {
                    Label("$title ", 13, p.muted)
                    Label(
                        "$n 台",
                        13,
                        if (n == 0 || title == "未设日期") p.text
                        else if (title == "已过期") p.danger else p.amber,
                        semi,
                    )
                }
            }
        }
}

@Composable
internal fun TransferTotals(nodes: List<RowData>, snapshot: RowData?, open: (RowData) -> Unit) {
    val p = ink
    val active = nodes.filter { it.flag("online") }
    val totals =
        directions.keys.associateWith { key ->
            val values = active.mapNotNull { it.num(key) }
            snapshot?.num(key) ?: values.takeIf { it.isNotEmpty() }?.sum()
        }
    val traces =
        remember(snapshot) {
            directions.keys.associateWith { snapshot?.series(it + "Trend").orEmpty() }
        }
    val peak = traces.values.maxOf { it.filterNotNull().maxOrNull() ?: 0.0 }.coerceAtLeast(1.0)
    val stacked = LocalDensity.current.fontScale > 1.18f
    FlowRow(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(17.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        maxItemsInEachRow = if (stacked) 1 else 2,
    ) {
        for ((key, name) in directions) {
            val tint = if (key == "down") p.accent else p.indigo
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Symbol(key, 17, tint)
                    Label(name, 15, tint, medium)
                }
                Label(speed(totals[key]), 19, p.text, semi)
                val trace = traces.getValue(key)
                if (trace.size >= 2) {
                    Spark(listOf(trace), listOf(tint), 42, peak, 0.0, grid = false, fill = true)
                    Label(
                        "60 秒峰值 " + speed(trace.filterNotNull().maxOrNull()),
                        13,
                        p.muted,
                        maxLines = 2,
                    )
                }
            }
        }
    }
    val key = totals.maxByOrNull { it.value ?: 0.0 }?.key ?: return
    val leading = active.maxByOrNull { it.num(key) ?: 0.0 } ?: return
    val share = rateShare(leading.num(key), totals[key]) ?: return
    if (share <= 50 || active.size < 2 || active.any { !it.has(key) }) return
    Row(
        Modifier.fillMaxWidth().padding(top = 6.dp).heightIn(min = 44.dp).press { open(leading) },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Label(leading.str("name"), 15, p.text, medium, Modifier.weight(1f), maxLines = 2)
        Label(directions.getValue(key) + "占比", 15, p.muted)
        Label(
            if (share > 99 && share < 100) ">99%" else percent(share),
            15,
            if (key == "up") p.indigo else p.accent,
            semi,
        )
        Symbol("chevron", 15, p.hint)
    }
}
