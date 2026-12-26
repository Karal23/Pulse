package cc.pulsemonitor.pulse

import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.core.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.launch

// Compose the list at its saved position during a transition only. Outside a
// transition the detail has exclusive use of the screen and its history feed.
internal class NodeMotion(active: Boolean) {
    val reveal = Animatable(if (active) 1f else 0f)
    val underlay by derivedStateOf { reveal.value < 1f }

    suspend fun dismiss(remove: () -> Unit) {
        reveal.animateTo(0f, tween(245, easing = FastOutSlowInEasing))
        remove()
    }
}

@Composable
internal fun NodeStack(
    motion: NodeMotion,
    active: Boolean,
    origin: Rect?,
    onPop: () -> Unit,
    collection: @Composable () -> Unit,
    detail: @Composable () -> Unit,
) {
    val reveal = motion.reveal
    LaunchedEffect(motion, active) {
        if (active) reveal.animateTo(1f, tween(320, easing = FastOutSlowInEasing))
        else reveal.snapTo(0f)
    }
    if (active)
        key(motion) {
            val scope = rememberCoroutineScope()
            PredictiveBackHandler { events ->
                try {
                    val animate = currentCoroutineContext()[MotionDurationScale]?.scaleFactor != 0f
                    events.collect { event ->
                        if (animate) reveal.snapTo(1f - .72f * event.progress.coerceIn(0f, 1f))
                    }
                } catch (_: CancellationException) {
                    // The gesture's coroutine is already cancelled. The detail
                    // stays visible, so restore it from its composition scope.
                    scope.launch { reveal.animateTo(1f, spring(.92f, 520f)) }
                    return@PredictiveBackHandler
                }
                motion.dismiss(onPop)
            }
        }
    if (!active || motion.underlay) {
        Box(
            Modifier.fillMaxSize()
                .then(if (active) Modifier.clearAndSetSemantics {} else Modifier)
                .graphicsLayer {
                    val fraction = if (active) reveal.value else 0f
                    alpha = 1f - fraction * .16f
                    scaleX = 1f - .018f * fraction
                    scaleY = scaleX
                }
        ) {
            collection()
            if (active)
                Box(
                    Modifier.matchParentSize().pointerInput(Unit) {
                        awaitPointerEventScope {
                            while (true) awaitPointerEvent().changes.forEach { it.consume() }
                        }
                    }
                )
        }
    }
    if (active) {
        Box(
            Modifier.fillMaxSize().graphicsLayer {
                val t = reveal.value.coerceIn(0f, 1f)
                val remaining = 1f - t
                val source = origin?.takeIf {
                    it.width > 0 &&
                        it.height > 0 &&
                        it.right <= size.width &&
                        it.bottom <= size.height
                }
                transformOrigin = TransformOrigin(.5f, 0f)
                val start = source?.let { (it.width / size.width).coerceIn(.35f, 1f) } ?: .97f
                scaleX = start * remaining + t
                scaleY = scaleX
                translationX =
                    (source?.let { it.center.x - size.width / 2 } ?: size.width) * remaining
                translationY = (source?.top ?: 0f) * remaining
                alpha = (t * 4f).coerceIn(0f, 1f)
                clip = t < 1f
                if (clip) {
                    val begin =
                        source?.let { (it.height / start).coerceAtMost(size.height) } ?: size.height
                    val height = begin * remaining + size.height * t
                    shape = RevealShape(height, 24.dp.toPx() * remaining / scaleX)
                } else shape = RectangleShape
            }
        ) {
            detail()
        }
    }
}

private class RevealShape(private val height: Float, private val radius: Float) : Shape {
    override fun createOutline(
        size: Size,
        layoutDirection: LayoutDirection,
        density: Density,
    ): Outline = Outline.Rounded(RoundRect(0f, 0f, size.width, height, CornerRadius(radius)))
}
