package cc.pulsemonitor.pulse

import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.unit.*
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.*

internal val resources = linkedMapOf("cpu" to "CPU", "memory" to "内存", "disk" to "磁盘")
internal val directions = linkedMapOf("down" to "下载", "up" to "上传")

internal fun decimal(value: Double?, digits: Int = 1): String {
    if (value == null || !value.isFinite()) return "—"
    if (digits == 0) return round(value).toLong().toString()
    return java.math.BigDecimal.valueOf(value)
        .setScale(digits, java.math.RoundingMode.HALF_EVEN)
        .stripTrailingZeros()
        .toPlainString()
}

internal fun percent(value: Double?, digits: Int = 0): String {
    value ?: return "—"
    return if (value > 0 && value < if (digits == 0) 1.0 else .1) {
        if (digits == 0) "<1%" else "<0.1%"
    } else decimal(value, digits) + "%"
}

internal fun latencyText(ping: Double?, loss: Double?, raised: Boolean = false): String =
    when {
        (loss ?: 0.0) >= 100 -> "全丢包"
        ping == null -> "—"
        else -> (if (raised) "↗ " else "") + decimal(ping) + " ms"
    }

internal fun quantity(
    input: Double?,
    speed: Boolean = false,
    base: Int = 1024,
): Pair<String, String> {
    if (input == null) return "—" to ""
    var n: Double = input
    var unit = 0
    val units = listOf("B", "KB", "MB", "GB", "TB", "PB")
    while (n >= base && unit < units.lastIndex) {
        n /= base
        unit++
    }
    val digits =
        when {
            n >= 100 || speed && unit == 0 -> 0
            !speed || n >= 10 -> 1
            else -> 2
        }
    return decimal(n, digits) to units[unit] + if (speed) "/s" else ""
}

internal fun bytes(value: Double?, base: Int = 1024): String =
    quantity(value, base = base).let { (n, u) -> "$n $u".trim() }

internal fun speed(value: Double?): String = quantity(value, true).let { (n, u) -> "$n $u".trim() }

internal fun RowData.traffic(key: String): String {
    val base = optInt("base", 1024)
    return bytes(num(key), base)
}

internal fun quotaSummary(limited: Int, measured: Int) =
    if (limited == measured) "$limited 台有限额" else "已统计 $measured/$limited 台"

internal fun RowData.hasLoss() = rows("lines").any { (it.num("loss") ?: 0.0) > 0 }

internal fun RowData.rising() = rows("lines").any { it.flag("elevated") }

internal fun RowData.country(): String? =
    str("region")
        .takeIf { it.length == 2 && it.all { c -> c in 'A'..'Z' || c in 'a'..'z' } }
        ?.let {
            when (it.uppercase()) {
                "CN" -> "中国大陆"
                "HK" -> "香港"
                "MO" -> "澳门"
                else ->
                    Locale.Builder()
                        .setRegion(it)
                        .build()
                        .getDisplayCountry(Locale.SIMPLIFIED_CHINESE)
            }
        }

internal fun RowData.subtitle(): String =
    listOfNotNull(
            country(),
            str("group").takeIf { it.isNotEmpty() },
        )
        .joinToString(" · ")

internal fun RowData.balance(): String =
    when {
        !has("limit") -> "未设限额"
        !has("remaining") -> "余量未知"
        (num("percent") ?: 0.0) > 100.0 ->
            "超出 " + bytes(num("used")!! - num("limit")!!, optInt("base", 1024))
        else -> "剩余 " + traffic("remaining")
    }

internal fun RowData.expiryInk(p: Ink) =
    when {
        !has("days") -> p.muted
        optInt("days") <= 0 -> p.danger
        optInt("days") <= 7 -> p.amber
        else -> p.muted
    }

internal fun RowData.balanceInk(p: Ink) =
    when {
        !has("percent") -> p.muted
        optDouble("percent") >= 100 -> p.danger
        optDouble("percent") >= optDouble("alertPercent", 90.0) -> p.amber
        else -> p.text
    }

internal fun timeText(epoch: Double?, pattern: String = "HH:mm:ss"): String {
    epoch ?: return "—"
    return DateTimeFormatter.ofPattern(pattern, Locale.SIMPLIFIED_CHINESE)
        .withZone(ZoneId.of("Asia/Shanghai"))
        .format(Instant.ofEpochSecond(epoch.toLong()))
}

internal fun ageText(at: Double?, now: Double?): String {
    if (now == null || at == null) return "暂无上报"
    val seconds = max(0L, (now - at).roundToLong())
    return when {
        seconds >= 86400 -> "${seconds/86400} 天前上报"
        seconds >= 3600 -> "${seconds/3600} 小时前上报"
        seconds >= 60 -> "${seconds/60} 分钟前上报"
        else -> "$seconds 秒前上报"
    }
}

@Composable
internal fun ValueLabel(
    value: Double?,
    modifier: Modifier = Modifier,
    speed: Boolean = true,
    base: Int = 1024,
    size: Int = 22,
    unit: Int = 13,
    weight: FontWeight = semi,
) {
    val (n, u) = quantity(value, speed, base)
    Row(
        modifier,
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Label(n, size, ink.text, weight, Modifier.alignByBaseline())
        if (u.isNotEmpty()) Label(u, unit, ink.muted, medium, Modifier.alignByBaseline())
    }
}

internal val loadStops =
    arrayOf(
        0f to Color(0xFF029758),
        .36f to Color(0xFF20BF57),
        .62f to Color(0xFFBACA28),
        .82f to Color(0xFFFFAC1A),
        1f to Color(0xFFFF3B30),
    )

@Composable
internal fun Meter(value: Double?, height: Int = 4) {
    val target = ((value ?: 0.0) / 100.0).toFloat().coerceIn(0f, 1f)
    val amount by animateFloatAsState(target, tween(300), label = "utilization")
    val p = ink
    Canvas(Modifier.fillMaxWidth().height(height.dp)) {
        val corner = CornerRadius(size.height / 2)
        drawRoundRect(p.text.copy(.075f), cornerRadius = corner)
        if (p.skin?.mark != null) {
            if (amount > 0)
                drawPath(
                    p.skin.mark.path(size.width * amount, size.height),
                    Brush.horizontalGradient(*loadStops),
                )
        } else if (amount > 0)
            drawRoundRect(
                Brush.horizontalGradient(*loadStops),
                size = Size(size.width * amount, size.height),
                cornerRadius = corner,
            )
    }
}

@Composable
internal fun Orb(tint: Color, active: Boolean = true) {
    val ripple = remember { Animatable(0f) }
    LaunchedEffect(active) {
        if (active && android.animation.ValueAnimator.areAnimatorsEnabled()) {
            ripple.animateTo(1f, infiniteRepeatable(tween(2300, easing = LinearEasing)))
        }
    }
    Canvas(Modifier.size(23.dp).graphicsLayer()) {
        val pulse = ripple.value
        drawCircle(tint.copy(alpha = .13f), size.minDimension / 2)
        drawCircle(
            tint.copy(alpha = .24f * (1f - pulse)),
            size.minDimension * (.27f + .23f * pulse),
        )
        drawCircle(
            Brush.verticalGradient(
                listOf(lerp(tint, Color.White, .32f), tint),
                5.dp.toPx(),
                16.dp.toPx(),
            ),
            6.dp.toPx(),
        )
    }
}
