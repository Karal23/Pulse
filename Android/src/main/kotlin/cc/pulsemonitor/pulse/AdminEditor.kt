package cc.pulsemonitor.pulse

import android.app.DatePickerDialog
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.*
import java.time.LocalDate
import java.time.ZoneId

// Deltas keep rounded, inferred and unsupported values out of update requests.
internal class Draft(private val original: RowData) {
    val fields = mutableStateMapOf<String, String>()

    operator fun get(key: String) = fields[key] ?: original.str(key)

    operator fun set(key: String, value: String) {
        if (value == original.str(key)) fields.remove(key) else fields[key] = value
    }

    @Composable
    fun Input(
        key: String,
        title: String,
        hint: String = "选填",
        type: KeyboardType = KeyboardType.Text,
    ) {
        val p = ink
        val value = this[key]
        FormRow(title) {
            BasicTextField(
                value,
                { this@Draft[key] = it },
                Modifier.weight(1f)
                    .semantics { contentDescription = title }
                    .padding(vertical = 13.dp),
                singleLine = true,
                cursorBrush = SolidColor(p.accent),
                textStyle = TextStyle(fontSize = 16.sp, color = p.text, textAlign = TextAlign.End),
                keyboardOptions =
                    KeyboardOptions(
                        autoCorrectEnabled = false,
                        keyboardType = type,
                        imeAction = ImeAction.Done,
                    ),
                visualTransformation =
                    if (type == KeyboardType.Password) PasswordVisualTransformation()
                    else VisualTransformation.None,
                decorationBox = { field ->
                    Box(contentAlignment = Alignment.CenterEnd) {
                        if (value.isEmpty()) Label(hint, 16, p.hint)
                        field()
                    }
                },
            )
        }
    }

    @Composable
    fun SwitchField(key: String, title: String, negated: Boolean = false) {
        val checked = this[key].toBoolean() != negated
        FormRow(title) {
            Spacer(Modifier.weight(1f))
            PulseToggle(checked, ink.accent, title) { this@Draft[key] = (it != negated).toString() }
        }
    }

    @Composable
    fun Choice(key: String, title: String, choices: Map<String, String>) {
        val p = ink
        var show by remember { mutableStateOf(false) }
        val value = this[key]
        FormRow(title) {
            Spacer(Modifier.weight(1f))
            Box {
                Row(
                    Modifier.press { show = true }.padding(vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Label(choices[value] ?: value.ifEmpty { "选择" }, 16, p.accent)
                    Symbol("select", 15, p.accent)
                }
                Dropdown(
                    show,
                    { show = false },
                    choices.values.toList(),
                    choices.keys.indexOf(value),
                ) {
                    this@Draft[key] = choices.keys.elementAt(it)
                }
            }
        }
    }

    @Composable
    fun Expiration() {
        val today = LocalDate.now(ZoneId.of("Asia/Shanghai"))
        val current = get("expiry")
        val context = LocalContext.current
        FormRow("设置到期日") {
            Spacer(Modifier.weight(1f))
            PulseToggle(current.isNotEmpty(), ink.accent, "设置到期日") {
                this@Draft["expiry"] = if (it) today.toString() else ""
            }
        }
        if (current.isNotEmpty()) {
            Rule(18)
            FormRow("到期日") {
                Spacer(Modifier.weight(1f))
                val date = runCatching { LocalDate.parse(current) }.getOrNull()
                Label(
                    if (date == null) current
                    else "${date.year}年${date.monthValue}月${date.dayOfMonth}日",
                    16,
                    modifier =
                        Modifier.background(ink.text.copy(.08f), capsule)
                            .press {
                                val start = date ?: today
                                DatePickerDialog(
                                        context,
                                        { _, year, month, day ->
                                            this@Draft["expiry"] =
                                                LocalDate.of(year, month + 1, day).toString()
                                        },
                                        start.year,
                                        start.monthValue - 1,
                                        start.dayOfMonth,
                                    )
                                    .show()
                            }
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                )
            }
        }
    }
}

@Composable
internal fun FormRow(title: String, content: @Composable RowScope.() -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 54.dp).padding(horizontal = 18.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Label(title, 16, modifier = Modifier.widthIn(max = 156.dp), maxLines = 2)
        content()
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AdminEditor(
    model: PulseModel,
    op: String,
    original: RowData,
    servers: List<RowData>,
    close: () -> Unit,
    save: (Map<String, String>) -> Unit,
) {
    val p = ink
    val cf = model.selected?.str("backend") == "cf"
    val hub = model.selected?.str("backend") == "monitor"
    val lite = model.selected?.str("backend") == "lite"
    val adding = op == "addNode"
    val site = op == "saveSite"
    val assigning = op == "saveAssignments"
    val tabs =
        when {
            site && cf -> listOf("访问", "采集", "探测", "提醒")
            op == "saveNode" && cf -> listOf("信息", "套餐", "上报与探测")
            op == "saveNode" -> listOf("信息", "套餐")
            else -> emptyList()
        }
    var page by remember(original) { mutableIntStateOf(0) }
    val title =
        when {
            site -> if (cf) "站点设置" else "站点与访问权限"
            assigning -> "探测任务"
            adding -> "添加服务器"
            else -> "编辑服务器"
        }
    val draft = remember(original) { Draft(original) }
    val changed = draft.fields.keys.any { it != "code" }
    val becomingPublic = site && draft.fields["visible"] == "true"
    var discard by remember { mutableStateOf(false) }
    var confirm by remember { mutableStateOf(false) }
    val valid = !model.busy && changed && (site && cf || draft["name"].isNotBlank())
    fun dismiss() {
        if (!model.busy) {
            if (changed) discard = true else close()
        }
    }
    val sheet =
        rememberModalBottomSheetState(
            skipPartiallyExpanded = true,
            confirmValueChange = { target ->
                target != SheetValue.Hidden ||
                    (!model.busy && !draft.fields.keys.any { it != "code" })
            },
        )
    ModalBottomSheet(
        onDismissRequest = ::dismiss,
        modifier = Modifier.statusBarsPadding().padding(top = 8.dp),
        containerColor = p.page,
        sheetState = sheet,
        shape = RoundedCornerShape(topStart = 32.dp, topEnd = 32.dp),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.glass()) { PanelButton("close", "关闭", action = ::dismiss) }
            Label(title, 17, p.text, semi, Modifier.weight(1f), align = TextAlign.Center)
            Box(
                Modifier.size(46.dp)
                    .background(if (valid) p.accent else p.text.copy(.12f), capsule)
                    .semantics { contentDescription = "保存到面板" }
                    .press(valid) { confirm = true },
                contentAlignment = Alignment.Center,
            ) {
                if (model.busy) CircularProgressIndicator(Modifier.size(22.dp), color = p.accent)
                else
                    Symbol(
                        "check",
                        22,
                        if (valid) p.page else p.hint,
                    )
            }
        }
        if (tabs.isNotEmpty()) {
            val focus = LocalFocusManager.current
            Box(Modifier.padding(horizontal = 16.dp).padding(bottom = 14.dp)) {
                Segments(tabs, page) {
                    focus.clearFocus()
                    page = it
                }
            }
        }
        // Keep the buttons and picker stationary as each form changes height.
        Crossfade(
            targetState = page,
            modifier = if (tabs.isEmpty()) Modifier else Modifier.weight(1f).fillMaxWidth(),
            animationSpec = tween(160),
            label = "editor section",
        ) { section ->
            Column(
                Modifier.fillMaxWidth()
                    .imePadding()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp)
                    .padding(bottom = 34.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                with(draft) {
                    if (assigning) {
                        AssignmentFields(original)
                    } else if (site && section > 0) {
                        SiteFields(section, original, servers)
                    } else if (site) {
                        Tile {
                            if (cf)
                                FormRow("站点名称") {
                                    Label(
                                        draft["name"],
                                        16,
                                        p.muted,
                                        modifier = Modifier.weight(1f),
                                        align = TextAlign.End,
                                    )
                                }
                            else Input("name", "站点名称", "必填")
                            Rule(18)
                            SwitchField("visible", "允许访客访问")
                        }
                        if (cf) {
                            Label(
                                "面板显示",
                                16,
                                p.muted,
                                semi,
                                Modifier.padding(start = 18.dp, top = 10.dp),
                            )
                            Tile {
                                SwitchField("showTraffic", "流量")
                                Rule(18)
                                SwitchField("showExpiry", "到期日")
                                Rule(18)
                                SwitchField("showPrice", "价格")
                                Rule(18)
                                SwitchField("showProbes", "线路详情")
                            }
                            AccessSummary(original)
                        }
                    } else {
                        if (section == 0) {
                            Tile {
                                Input("name", "名称", "必填")
                                if (!adding || cf) {
                                    Rule(18)
                                    Input("group", "分组", if (cf) "Default" else "选填")
                                }
                                if (cf) {
                                    Rule(18)
                                    Input("override", "地区代码", "自动")
                                    Rule(18)
                                    Input("interfaces", "网卡", "自动")
                                }
                                if (!adding) {
                                    if (cf) {
                                        Rule(18)
                                        Input("tags", "标签", "逗号分隔")
                                    }
                                    Rule(18)
                                    Input("note", if (cf) "备注" else "公开备注")
                                    Rule(18)
                                    SwitchField("hidden", "访客可见", true)
                                    if (cf) {
                                        Rule(18)
                                        SwitchField("silenceOffline", "关闭离线提醒")
                                        Rule(18)
                                        SwitchField("autoUpdate", "自动更新探针")
                                    }
                                }
                            }
                        } else if (section == 1) {
                            Tile {
                                Input("limit", "流量限额（GB）", "不限", KeyboardType.Decimal)
                                Rule(18)
                                val methods =
                                    linkedMapOf(
                                        "total" to "双向合计",
                                        "dl" to "仅下载",
                                        "ul" to "仅上传",
                                        "max" to "取较大值",
                                    )
                                if (!hub && !cf) methods["min"] = "取较小值"
                                Choice("method", "计量方式", methods)
                                if (cf || hub || lite) {
                                    Rule(18)
                                    Choice(
                                        "resetDay",
                                        "每月重置",
                                        ((if (cf || lite) 0 else 1)..31).associate {
                                            it.toString() to if (it == 0) "不重置" else "$it 日"
                                        },
                                    )
                                }
                                if (cf) {
                                    Rule(18)
                                    Input("alertPercent", "提醒阈值（%）", "跟随站点", KeyboardType.Number)
                                }
                                Rule(18)
                                Expiration()
                                Rule(18)
                                Input("price", "价格", "选填", KeyboardType.Decimal)
                                Rule(18)
                                Input("currency", "货币", if (hub) "CNY" else "选填")
                                if (cf) {
                                    Rule(18)
                                    Choice(
                                        "cycle",
                                        "计费周期",
                                        linkedMapOf(
                                            "month" to "每月",
                                            "quarter" to "每季",
                                            "half_year" to "每半年",
                                            "year" to "每年",
                                            "two_years" to "两年",
                                            "three_years" to "三年",
                                            "four_years" to "四年",
                                            "five_years" to "五年",
                                        ),
                                    )
                                }
                                if (!hub) {
                                    Rule(18)
                                    SwitchField("renews", "自动续期")
                                }
                            }
                            if (cf) {
                                FormTitle("流量校正（GB）")
                                Tile {
                                    Input("receiveCorrection", "下载校正", "未设置", KeyboardType.Decimal)
                                    Rule(18)
                                    Input("transmitCorrection", "上传校正", "未设置", KeyboardType.Decimal)
                                }
                            }
                        } else {
                            ReportingFields(original)
                        }
                    }
                    if (!cf && !hub) Tile { Input("code", "两步验证码", "如需", KeyboardType.Password) }
                }
            }
        }
    }
    if (discard)
        AlertDialog(
            onDismissRequest = { discard = false },
            title = { Label("放弃这次编辑？", 17, weight = semi) },
            dismissButton = { TextButton({ discard = false }) { Text("继续编辑") } },
            confirmButton = { TextButton(close) { Text("放弃", color = p.danger) } },
        )
    if (confirm)
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = {
                Label(
                    when {
                        becomingPublic -> "允许访客查看面板？"
                        adding -> "添加到面板？"
                        else -> "保存到面板？"
                    },
                    17,
                    weight = semi,
                )
            },
            text = {
                Label(
                    listOfNotNull(
                            model.selected?.str("title"),
                            draft["name"].takeIf { it.isNotEmpty() },
                        )
                        .joinToString(" · ") +
                        if (becomingPublic) "\n保存后，未登录的访客也能查看未隐藏的服务器。" else "",
                    maxLines = 4,
                )
            },
            dismissButton = { TextButton({ confirm = false }) { Text("取消") } },
            confirmButton = {
                TextButton({
                    confirm = false
                    save(draft.fields.toMap() + ("id" to original.str("id")))
                }) {
                    Text(
                        when {
                            becomingPublic -> "允许公开访问"
                            adding -> "添加"
                            else -> "保存"
                        }
                    )
                }
            },
        )
}
