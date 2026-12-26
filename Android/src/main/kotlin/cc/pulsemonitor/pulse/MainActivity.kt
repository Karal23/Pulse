package cc.pulsemonitor.pulse

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.unit.dp

class MainActivity : ComponentActivity() {
    private val model: PulseModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            val dark =
                when (model.mode) {
                    1 -> false
                    2 -> true
                    else -> isSystemInDarkTheme()
                }
            LaunchedEffect(dark) {
                val bars = if (dark) SystemBarStyle.dark(0) else SystemBarStyle.light(0, 0)
                enableEdgeToEdge(statusBarStyle = bars, navigationBarStyle = bars)
            }
            PulseAppearance(dark, model.theme) {
                Box(Modifier.fillMaxSize().background(ink.page)) {
                    when {
                        !model.ready ->
                            if (model.issue.isNotEmpty()) {
                                Column(
                                    Modifier.fillMaxSize().padding(28.dp),
                                    verticalArrangement = Arrangement.Center,
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                ) {
                                    Label(model.issue, 16, ink.muted, maxLines = 4)
                                    TextButton(onClick = model::start) { Text("重试") }
                                }
                            } else
                                CircularProgressIndicator(
                                    Modifier.align(Alignment.Center),
                                    color = ink.accent,
                                )
                        !model.connected -> Connect(model)
                        else -> key(model.state.str("session")) { Workspace(model) }
                    }
                }
            }
        }
    }

    override fun onStart() {
        super.onStart()
        model.start()
    }

    override fun onStop() {
        model.stop()
        super.onStop()
    }
}
