package cc.pulsemonitor.pulse

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.unit.*

@Composable
internal fun MenuRow(
    title: String,
    symbol: String,
    description: String = "",
    danger: Boolean = false,
    action: () -> Unit,
) {
    val p = ink
    Row(
        Modifier.fillMaxWidth()
            .heightIn(min = 54.dp)
            .press(action = action)
            .padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Symbol(symbol, 20, if (danger) p.danger else p.accent)
        Label(title, 16, if (danger) p.danger else p.text, modifier = Modifier.weight(1f))
        if (description.isNotEmpty())
            Label(description, 14, p.muted, modifier = Modifier.widthIn(max = 136.dp))
        if (!danger) Symbol("chevron", 15, p.hint)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun Settings(model: PulseModel, close: () -> Unit, next: (String) -> Unit) {
    val p = ink
    val panel = model.selected
    val combined = model.state.flag("combined")
    var removing by remember { mutableStateOf(false) }
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(
        onDismissRequest = close,
        sheetState = sheet,
        containerColor = p.page,
        shape = RoundedCornerShape(topStart = 32.dp, topEnd = 32.dp),
    ) {
        Column(
            Modifier.fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp)
                .padding(bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(15.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Label(if (combined) "全部面板" else "面板设置", 23, p.text, bold, Modifier.weight(1f))
                Box(Modifier.glass()) { PanelButton("close", "关闭", size = 19, action = close) }
            }
            Segments(modes, model.mode, model::setAppearance)
            Tile {
                MenuRow("主题与布局", "appearance", model.theme.name) { next("themes") }
            }
            if (combined) {
                Tile {
                    model.panels.forEachIndexed { index, row ->
                        if (index > 0) Rule(16)
                        MenuRow(row.str("title"), "panels", row.str("kind")) {
                            model.action("select", mapOf("id" to row.str("id")))
                            close()
                        }
                    }
                }
            } else if (panel != null) {
                Column(
                    Modifier.padding(horizontal = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Label(panel.str("title"), 17, p.text, semi)
                    Label(
                        panel.str("kind") +
                            " · " +
                            when {
                                panel.flag("signedIn") -> panel.str("user").ifBlank { "已登录" }
                                panel.flag("readOnly") -> "只读访问"
                                else -> "访客"
                            },
                        14,
                        p.muted,
                    )
                }
                Tile {
                    MenuRow("编辑连接", "globe") { next("edit") }
                    Rule(16)
                    if (panel.flag("signedIn"))
                        MenuRow("退出登录", "user", danger = true) {
                            model.action("signOut")
                            close()
                        }
                    else MenuRow("登录面板", "user") { next("login") }
                }
            }
            Tile {
                MenuRow("添加面板", "plus") { next("new") }
                if (!combined && panel != null) {
                    Rule(16)
                    MenuRow("移除此面板", "close", danger = true) { removing = true }
                }
            }
        }
    }
    if (removing && panel != null)
        AlertDialog(
            onDismissRequest = { removing = false },
            title = { Label("移除连接？", 18, weight = semi) },
            text = { Label("将从本机移除 " + panel.str("title") + " 及其登录信息。", maxLines = 4) },
            dismissButton = { TextButton({ removing = false }) { Text("取消") } },
            confirmButton = {
                TextButton({
                    model.action("remove", mapOf("id" to panel.str("id")))
                    removing = false
                    close()
                }) {
                    Text("移除", color = p.danger)
                }
            },
        )
}
