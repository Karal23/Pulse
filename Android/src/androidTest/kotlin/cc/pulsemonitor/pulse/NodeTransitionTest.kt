package cc.pulsemonitor.pulse

import android.os.SystemClock
import androidx.activity.BackEventCompat
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NodeTransitionTest {
    private fun awaitState(description: String, predicate: () -> Boolean) {
        val end = SystemClock.uptimeMillis() + 10000
        while (SystemClock.uptimeMillis() < end && !predicate()) SystemClock.sleep(25)
        assertTrue(description, predicate())
    }

    @Test
    fun backReturnsToTheLiveListAndCancelledGestureKeepsTheNextServer() {
        val motion = NodeMotion(false)
        var selection by mutableStateOf<String?>(null)
        var showingList by mutableStateOf(false)
        var displayed by mutableStateOf<String?>(null)
        ActivityScenario.launch(ComponentActivity::class.java).use { scenario ->
            scenario.onActivity { host ->
                host.setContent {
                    Box(Modifier.fillMaxSize()) {
                        val node = selection
                        NodeStack(
                            motion,
                            node != null,
                            Rect(40f, 240f, 440f, 650f),
                            onPop = { if (selection == node) selection = null },
                            collection = {
                                DisposableEffect(Unit) {
                                    showingList = true
                                    onDispose { showingList = false }
                                }
                            },
                            detail = {
                                DisposableEffect(node) {
                                    displayed = node
                                    onDispose { displayed = null }
                                }
                            },
                        )
                    }
                }
            }
            awaitState("Initial list") { showingList }
            for (id in listOf("right", "left")) {
                scenario.onActivity { selection = id }
                awaitState("Open $id") {
                    displayed == id && !showingList && motion.reveal.value == 1f
                }
                if (id == "left") {
                    scenario.onActivity {
                        it.onBackPressedDispatcher.dispatchOnBackStarted(
                            BackEventCompat(0f, 500f, 0f, 0)
                        )
                        it.onBackPressedDispatcher.dispatchOnBackProgressed(
                            BackEventCompat(180f, 500f, .5f, 0)
                        )
                    }
                    awaitState("Preview previous screen") {
                        showingList && motion.reveal.value < 1f
                    }
                    scenario.onActivity { it.onBackPressedDispatcher.dispatchOnBackCancelled() }
                    awaitState("Cancelled gesture restores detail") {
                        displayed == id && !showingList && motion.reveal.value == 1f
                    }
                }
                scenario.onActivity { it.onBackPressedDispatcher.onBackPressed() }
                awaitState("Tap targets restored after $id") {
                    showingList && displayed == null && selection == null
                }
            }
        }
    }
}
