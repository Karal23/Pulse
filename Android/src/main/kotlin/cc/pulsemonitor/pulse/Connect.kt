package cc.pulsemonitor.pulse

import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.foundation.text.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.platform.*
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.*
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import kotlin.math.*

internal val backends =
    linkedMapOf(
        "" to "自动识别",
        "cf" to "CF-Server-Monitor",
        "komari" to "Komari",
        "monitor" to "极简探针",
        "lite" to "Lite",
        "nezha" to "Nezha Zero",
    )
internal val modes = listOf("跟随系统", "浅色", "深色")

@Composable
internal fun Dropdown(
    show: Boolean,
    dismiss: () -> Unit,
    options: List<String>,
    selected: Int = -1,
    select: (Int) -> Unit,
) {
    DropdownMenu(
        show,
        onDismissRequest = dismiss,
        shape = RoundedCornerShape(22.dp),
        containerColor = ink.card,
        shadowElevation = 10.dp,
        modifier = Modifier.widthIn(min = 174.dp),
    ) {
        options.forEachIndexed { index, title ->
            if (index > 0) Rule(16)
            DropdownMenuItem(
                text = { Label(title, maxLines = 2) },
                leadingIcon =
                    if (selected < 0) null
                    else {
                        {
                            if (selected == index) Symbol("check", 18)
                            else Spacer(Modifier.size(18.dp))
                        }
                    },
                onClick = {
                    dismiss()
                    select(index)
                },
            )
        }
    }
}

@Composable
internal fun Entry(
    text: String,
    hint: String,
    icon: String,
    secret: Boolean = false,
    input: KeyboardType = KeyboardType.Text,
    set: (String) -> Unit,
) {
    val p = ink
    Row(
        Modifier.fillMaxWidth().heightIn(min = 54.dp).padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Symbol(icon, 20, p.muted)
        Spacer(Modifier.width(17.dp))
        BasicTextField(
            text,
            set,
            Modifier.weight(1f).semantics { contentDescription = hint }.padding(vertical = 13.dp),
            singleLine = true,
            cursorBrush = SolidColor(p.accent),
            textStyle = TextStyle(fontSize = 17.sp, color = p.text),
            visualTransformation =
                if (secret) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions =
                KeyboardOptions(
                    autoCorrectEnabled = false,
                    keyboardType = if (secret) KeyboardType.Password else input,
                    imeAction = ImeAction.Done,
                ),
            decorationBox = { field ->
                Box(contentAlignment = Alignment.CenterStart) {
                    if (text.isEmpty()) Label(hint, 17, p.hint)
                    field()
                }
            },
        )
        if (text.isNotEmpty())
            Box(Modifier.size(28.dp).press { set("") }, contentAlignment = Alignment.Center) {
                Symbol("close", 18, p.muted)
            }
    }
}

@Composable
internal fun PrimaryButton(
    text: String,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val color = ink.accent
    Box(
        modifier
            .height(54.dp)
            .graphicsLayer { alpha = if (enabled) 1f else .45f }
            .press(enabled, onClick)
            .clip(capsule)
            .background(
                Brush.verticalGradient(
                    listOf(lerp(color, Color.White, .08f), lerp(color, Color.Black, .10f))
                )
            ),
        contentAlignment = Alignment.Center,
    ) {
        Label(text, 17, if (ink.dark) Color.Black else Color.White, semi)
    }
}

@Composable
internal fun Connect(
    model: PulseModel,
    edit: RowData? = null,
    leave: (() -> Unit)? = null,
    initialLogin: Boolean = false,
) {
    var themes by remember { mutableStateOf(false) }
    val p = ink
    val focus = LocalFocusManager.current
    var kind by remember { mutableStateOf(edit?.str("backend").orEmpty()) }
    var address by remember { mutableStateOf(edit?.str("address").orEmpty()) }
    var nickname by remember { mutableStateOf(edit?.str("nickname").orEmpty()) }
    var keepSecret by remember { mutableStateOf(edit?.flag("readOnly") == true) }
    var secret by remember { mutableStateOf("") }
    var agent by remember { mutableStateOf(edit?.str("agent").orEmpty()) }
    var showingAgent by remember { mutableStateOf(false) }
    var login by remember { mutableStateOf(initialLogin) }
    var user by remember { mutableStateOf("") }
    var credential by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var apiKey by remember { mutableStateOf(false) }
    var nezhaMethod by remember { mutableIntStateOf(0) }
    var menu by remember { mutableStateOf("") }
    if (themes) {
        ThemePage(model) { themes = false }
        return
    }
    val usesRPC = kind == "komari" || kind == "lite"
    val nezha = kind == "nezha"
    val showSecret = kind == "" || kind == "cf"
    val canSubmit = address.isNotBlank() && !model.busy
    val density = LocalDensity.current
    val keyboard = WindowInsets.ime.getBottom(density) > 0
    fun chooseKind(next: String) {
        if (next != kind) {
            credential = ""
            user = ""
            code = ""
            apiKey = false
            nezhaMethod = 0
            if (next.isNotEmpty() && next != "cf") secret = ""
        }
        kind = next
        model.issue = ""
    }
    fun showLogin() {
        focus.clearFocus()
        model.issue = ""
        if (kind.isEmpty() && secret.isBlank()) {
            model.action("identify", mapOf("address" to address.trim(), "agent" to agent)) {
                chooseKind(it.str("loginBackend"))
                login = true
            }
        } else login = true
    }
    fun submit() {
        focus.clearFocus()
        model.action(
            "connect",
            mapOf(
                "editing" to (edit != null).toString(),
                "nickname" to nickname,
                "keepSecret" to keepSecret.toString(),
                "backend" to kind,
                "agent" to agent,
                "address" to address.trim(),
                "password" to if (showSecret) secret else "",
                "login" to login.toString(),
                "user" to user,
                "credential" to credential,
                "code" to code,
                "apiKey" to (apiKey || nezha && nezhaMethod == 0).toString(),
                "viewer" to (nezha && nezhaMethod == 1).toString(),
            ),
        ) {
            if (it.has("loginBackend")) {
                chooseKind(it.str("loginBackend"))
                login = true
            } else leave?.invoke()
        }
    }
    BackHandler(enabled = leave != null || login) {
        if (login && !initialLogin) login = false else leave?.invoke()
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        PageBackground(true)
        val small = maxHeight < 600.dp || keyboard
        val above = if (small) 85.dp else (maxHeight * .160f).coerceAtMost(175.dp)
        Column(
            Modifier.fillMaxSize()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(bottom = 32.dp)
                .navigationBarsPadding(),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.height(if (login) 112.dp else above))
            if (!login && !small) {
                val banner = p.skin?.header
                if (banner != null)
                    ThemeIllustration(
                        banner,
                        Modifier.height(142.dp),
                        !showingAgent && menu.isEmpty(),
                    )
                else PulseWave(!showingAgent && menu.isEmpty())
                Spacer(Modifier.height(16.dp))
            }
            Label(
                if (login) "登录面板"
                else if (edit != null) "编辑面板" else if (leave != null) "添加面板" else "Pulse",
                34,
                p.text,
                bold,
                Modifier.marked(),
                lettering = 40,
            )
            Spacer(Modifier.height(7.dp))
            Label(
                "CF-Server-Monitor · Komari · 极简探针\nLite · Nezha Zero",
                if (this@BoxWithConstraints.maxWidth.value / density.fontScale < 340) 14 else 15,
                p.muted,
                modifier = Modifier.padding(horizontal = 14.dp),
                maxLines = 2,
                align = TextAlign.Center,
            )
            Spacer(Modifier.height(if (small) 18.dp else 37.dp))
            Column(Modifier.widthIn(max = 490.dp).fillMaxWidth().padding(horizontal = 24.dp)) {
                Tile(radius = 24) {
                    Box {
                        Row(
                            Modifier.fillMaxWidth()
                                .heightIn(min = 50.dp)
                                .press { menu = "type" }
                                .padding(horizontal = 16.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Symbol("panels", 20, p.muted)
                            Spacer(Modifier.width(17.dp))
                            Label("面板类型", 16)
                            Spacer(Modifier.weight(1f))
                            Label(
                                backends.getValue(kind),
                                16,
                                p.accent,
                                modifier = Modifier.widthIn(max = 195.dp),
                            )
                            Symbol("select", 16, p.accent)
                        }
                        Dropdown(
                            menu == "type",
                            { menu = "" },
                            backends.values.toList(),
                            backends.keys.indexOf(kind),
                        ) {
                            chooseKind(backends.keys.elementAt(it))
                        }
                    }
                    if (edit != null && !login) {
                        Rule(54)
                        Entry(nickname, "面板别名（可选）", "user") { nickname = it }
                    }
                    Rule(54)
                    Entry(address, "面板域名或 HTTPS 地址", "globe", input = KeyboardType.Uri) {
                        address = it
                        model.issue = ""
                    }
                    if (showSecret) {
                        Rule(54)
                        val sameOrigin =
                            edit?.str("address") == address.trim() && edit?.str("backend") == kind
                        Entry(
                            secret,
                            if (keepSecret && sameOrigin) "保留已存 App 口令" else "App 口令（可选）",
                            "key",
                            true,
                        ) {
                            secret = it
                            model.issue = ""
                        }
                        if (edit?.flag("readOnly") == true && sameOrigin && secret.isEmpty()) {
                            Rule(54)
                            Row(
                                Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Label("保留只读口令", 16, modifier = Modifier.weight(1f))
                                PulseToggle(keepSecret, p.accent, "保留只读口令") { keepSecret = it }
                            }
                        }
                    }
                    if (login) {
                        if (nezha) {
                            Box(Modifier.padding(horizontal = 12.dp, vertical = 8.dp)) {
                                Segments(listOf("API Token", "查看密码", "账号密码"), nezhaMethod) {
                                    if (it != nezhaMethod) {
                                        nezhaMethod = it
                                        credential = ""
                                        model.issue = ""
                                    }
                                }
                            }
                        }
                        if (kind != "monitor" && !apiKey && (!nezha || nezhaMethod == 2)) {
                            Rule(54)
                            Entry(user, "用户名", "user") {
                                user = it
                                model.issue = ""
                            }
                        }
                        Rule(54)
                        Entry(
                            credential,
                            when {
                                nezha && nezhaMethod == 0 -> "API Token"
                                nezha && nezhaMethod == 1 -> "查看密码"
                                apiKey -> "系统 API Key"
                                kind == "monitor" -> "应急密码"
                                else -> "密码"
                            },
                            "key",
                            true,
                        ) {
                            credential = it
                            model.issue = ""
                        }
                        if ((usesRPC || kind.isEmpty()) && !apiKey) {
                            Rule(54)
                            Entry(code, "两步验证码（按需填写）", "clock", input = KeyboardType.Number) {
                                code = it
                            }
                        }
                        if (usesRPC) {
                            Rule(54)
                            Row(
                                Modifier.fillMaxWidth().padding(horizontal = 16.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Label("使用系统 API Key")
                                Spacer(Modifier.weight(1f))
                                PulseToggle(apiKey, p.accent, "使用系统 API Key") {
                                    apiKey = it
                                    credential = ""
                                }
                            }
                        }
                    }
                    Spacer(Modifier.height(1.dp))
                }
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 62.dp).padding(horizontal = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Label(
                        if (showSecret) "CF 可用只读口令"
                        else if (usesRPC) "支持两步验证和 API Key"
                        else if (nezha && login && nezhaMethod == 2) "账号登录需开启 V1 兼容接口"
                        else if (nezha) "只读访问 · 私有面板请登录" else "私有面板可用应急密码",
                        13,
                        p.muted,
                        modifier = Modifier.weight(1f),
                        maxLines = 2,
                    )
                    Row(
                        Modifier.height(44.dp).press { showingAgent = true },
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Symbol("agent", 15, p.accent)
                        Spacer(Modifier.width(6.dp))
                        Label("User-Agent", 13, p.accent, medium)
                    }
                }
                if (model.issue.isNotEmpty())
                    Label(
                        model.issue,
                        14,
                        p.danger,
                        modifier = Modifier.padding(bottom = 12.dp),
                        maxLines = 5,
                    )
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    PrimaryButton(
                        when {
                            model.busy -> "正在连接…"
                            login -> "登录并连接"
                            edit != null -> "保存并连接"
                            else -> "连接面板"
                        },
                        canSubmit && (!login || credential.isNotEmpty()),
                        Modifier.weight(1f),
                    ) {
                        submit()
                    }
                    if (!login) {
                        Row(
                            Modifier.height(54.dp)
                                .press(canSubmit) { showLogin() }
                                .glass()
                                .padding(horizontal = 18.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Symbol("user", 20, if (canSubmit) p.text else p.muted)
                            Spacer(Modifier.width(8.dp))
                            Label("登录", 16, if (canSubmit) p.text else p.muted, semi)
                        }
                    }
                }
            }
        }
        Row(
            Modifier.fillMaxWidth()
                .statusBarsPadding()
                .padding(horizontal = 16.dp, vertical = 17.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (leave != null || login)
                Box(Modifier.glass()) {
                    PanelButton("back", "返回") {
                        if (login && !initialLogin) login = false else leave?.invoke()
                    }
                }
            Spacer(Modifier.weight(1f))
            Box(Modifier.glass()) {
                PanelButton("appearance", "外观") { menu = "appearance" }
                Dropdown(menu == "appearance", { menu = "" }, modes + "主题与布局", model.mode) {
                    if (it == 3) themes = true else model.setAppearance(it)
                }
            }
        }
    }
    if (showingAgent) {
        var draft by remember { mutableStateOf(agent) }
        Dialog(onDismissRequest = { showingAgent = false }) {
            Tile {
                Label("User-Agent", 18, p.text, semi, Modifier.padding(18.dp))
                Rule()
                Entry(draft, "使用默认值", "agent") { draft = it }
                Rule()
                Row(Modifier.fillMaxWidth().height(50.dp)) {
                    for (save in listOf(false, true)) Box(
                        Modifier.fillMaxHeight().weight(1f).press {
                            if (save) agent = draft.trim()
                            showingAgent = false
                        },
                        contentAlignment = Alignment.Center,
                    ) {
                        Label(if (save) "完成" else "取消", 17, p.accent)
                    }
                }
            }
        }
    }
}

@Composable
private fun PulseWave(running: Boolean) {
    val p = ink
    val progress = remember { Animatable(0f) }
    LaunchedEffect(running) {
        if (running && android.animation.ValueAnimator.areAnimatorsEnabled()) {
            progress.animateTo(1f, infiniteRepeatable(tween(7000, easing = LinearEasing)))
        }
    }
    Canvas(Modifier.widthIn(max = 540.dp).fillMaxWidth().height(142.dp)) {
        val phase = progress.value * 2 * PI
        val gradient =
            Brush.horizontalGradient(
                listOf(Color.Transparent, Color(0xFF30C1E6), p.accent, p.indigo, Color.Transparent)
            )
        val shape = Path()
        for (i in -10..10) {
            val angle = phase - i * .18
            val shift = .019 * sin(angle)
            val amplitude = 1 + .105 * sin(angle - 1.1)
            val d = i * (.009 + .0018 * sin(phase))
            val mid = .5 + d * .8
            val top = .10 + abs(d) * 2.4
            val bottom = 1 - top
            fun x(u: Double) = (size.width * (u + shift * sin(PI * u))).toFloat()
            fun y(v: Double) = (size.height * (.5 + (v - .5) * amplitude)).toFloat()
            shape.reset()
            shape.moveTo(0f, y(mid))
            shape.cubicTo(x(.08), y(mid - d), x(.20), y(mid), x(.24), y(mid))
            shape.cubicTo(x(.35 + d), y(mid), x(.34 + d), y(top), x(.422 + d), y(top))
            shape.cubicTo(x(.51 + d), y(top), x(.49 + d), y(bottom), x(.578 + d), y(bottom))
            shape.cubicTo(x(.66 + d), y(bottom), x(.65 + d), y(mid), x(.76), y(mid))
            shape.cubicTo(x(.80), y(mid), x(.92), y(mid - d), x(1.0), y(mid))
            drawPath(
                shape,
                gradient,
                alpha = if (i == 0) 1f else .42f - abs(i) * .026f,
                style = Stroke((if (i == 0) 4.5.dp else 1.15.dp).toPx(), cap = StrokeCap.Round),
            )
        }
    }
}
