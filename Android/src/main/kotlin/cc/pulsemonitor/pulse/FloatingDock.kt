package cc.pulsemonitor.pulse

import android.graphics.RenderEffect as PlatformEffect
import android.graphics.RuntimeShader
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.layer.*
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import kotlin.math.*

private val tabIcons = listOf("home", "compare", "lines", "agent")

// Track consumed movement, not a row's position. A live data update can change
// the list height without the user's finger moving.
internal class DockScroll(private val list: LazyListState, density: Density) :
    NestedScrollConnection {
    private val atTop = with(density) { 42.dp.roundToPx() }
    private val hide = with(density) { 24.dp.toPx() }
    private val reveal = with(density) { 14.dp.toPx() }
    private var travel = 0f
    var expanded by mutableStateOf(true)
        private set

    fun expand() {
        expanded = true
        travel = 0f
    }

    override fun onPostScroll(
        consumed: Offset,
        available: Offset,
        source: NestedScrollSource,
    ): Offset {
        if (list.firstVisibleItemIndex == 0 && list.firstVisibleItemScrollOffset <= atTop) {
            expand()
        } else if (consumed.y != 0f) {
            if (travel * consumed.y < 0f) travel = 0f
            travel = (travel + consumed.y).coerceIn(-hide, reveal)
            if (travel <= -hide) expanded = false
            if (travel >= reveal) expand()
        }
        return Offset.Zero
    }
}

// The input is a small blurred copy of the scene under the capsule. Sample
// toward its centre along the curved rim, leaving the text layer untouched.
@RequiresApi(33)
private class GlassLens(radius: Float) {
    private val shader =
        RuntimeShader(
            """
        uniform shader scene;
        uniform float2 bounds;

        half4 main(float2 point) {
            float2 p = point - bounds * 0.5;
            float r = bounds.y * 0.5;
            float span = max(0.0, bounds.x * 0.5 - r);
            p.x -= clamp(p.x, -span, span);
            float len = length(p);
            float2 normal = p / max(1.0, len);
            float t = smoothstep(0.56, 1.0, len / r);
            float2 samplePoint = point - normal * (r * 0.29 * t * t);
            half4 color = scene.eval(samplePoint);
            float specular = pow(abs(dot(normal, float2(0.54, 0.84))), 5.0);
            return mix(color, half4(1.0), half(specular * t * t * 0.32));
        }
    """
        )
    private val blur =
        PlatformEffect.createBlurEffect(radius, radius, android.graphics.Shader.TileMode.CLAMP)
    private var extent = IntSize.Zero
    private var filter: RenderEffect? = null

    fun effect(size: IntSize): RenderEffect? {
        if (size != extent) {
            extent = size
            shader.setFloatUniform("bounds", size.width.toFloat(), size.height.toFloat())
            val lens = PlatformEffect.createRuntimeShaderEffect(shader, "scene")
            filter = PlatformEffect.createChainEffect(lens, blur).asComposeRenderEffect()
        }
        return filter
    }
}

// Reuse the content display list. Only blur the pixels below the floating bar.
@Composable
internal fun BoxScope.Dock(
    tabNames: List<String>,
    tab: Int,
    count: Int,
    dock: DockScroll,
    content: GraphicsLayer,
    select: (Int) -> Unit,
) {
    val p = ink
    val blur = rememberGraphicsLayer()
    val radius = with(LocalDensity.current) { 8.dp.toPx() }
    val insets =
        WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding().coerceAtLeast(12.dp)
    val width = if (count == 3) 274.dp else 362.dp
    val progress by
        animateFloatAsState(if (dock.expanded) 1f else 0f, spring(.88f, 480f), label = "dock")
    val indicator by animateFloatAsState(tab.toFloat(), spring(.82f, 560f), label = "selected")
    val scale = progress.coerceIn(0f, 1f)
    val background = if (p.dark) Color(0xFF232326) else Color(0xFFF7F7F8)
    val shouldBlur = Build.VERSION.SDK_INT >= 31
    val lens = remember(radius) { if (Build.VERSION.SDK_INT >= 33) GlassLens(radius) else null }
    val frost =
        remember(radius) { if (shouldBlur) BlurEffect(radius, radius, TileMode.Clamp) else null }
    Box(
        Modifier.align(Alignment.BottomCenter)
            .padding(horizontal = 14.dp)
            .padding(bottom = insets)
            .widthIn(max = width)
            .fillMaxWidth(),
        contentAlignment = Alignment.CenterStart,
    ) {
        BoxWithConstraints(Modifier.fillMaxWidth().height(62.dp)) {
            val available = maxWidth
            val dockWidth = 62.dp + (available - 62.dp) * scale
            val segment = (available - 10.dp) / count
            val cell = 52.dp + (segment - 52.dp) * scale
            val titles = ((scale - .48f) / .52f).coerceIn(0f, 1f)
            val labelOffset = 6.3.dp * LocalDensity.current.fontScale.coerceAtMost(1.5f)
            Box(
                Modifier.width(dockWidth)
                    .height(54.dp + 8.dp * scale)
                    .align(Alignment.CenterStart)
                    .shadow(
                        10.dp,
                        capsule,
                        ambientColor = Color.Black.copy(.14f),
                        spotColor = Color.Black.copy(.13f),
                    )
                    .clip(capsule)
                    .drawBehind {
                        if (shouldBlur && content.size.width > 0) {
                            val x = -(content.size.width - available.toPx()) / 2
                            val y =
                                -content.size.height +
                                    insets.toPx() +
                                    31.dp.toPx() +
                                    size.height / 2
                            val extent = IntSize(size.width.roundToInt(), size.height.roundToInt())
                            blur.renderEffect =
                                if (Build.VERSION.SDK_INT >= 33) lens?.effect(extent) else frost
                            blur.record(size = extent) {
                                translate(x, y) { drawLayer(content) }
                            }
                            drawLayer(blur)
                        }
                    }
                    .background(
                        Brush.verticalGradient(
                            listOf(
                                background.copy(if (shouldBlur) .76f else .98f),
                                background.copy(if (shouldBlur) .60f else .95f),
                                background.copy(if (shouldBlur) .70f else .98f),
                            )
                        )
                    )
                    .border(
                        .75.dp,
                        Brush.linearGradient(
                            listOf(
                                Color.White.copy(if (p.dark) .22f else .98f),
                                p.text.copy(.16f),
                                Color.White.copy(.52f),
                            )
                        ),
                        capsule,
                    )
            ) {
                // Keep the selected icon on the glass as it contracts into a single button.
                // Interpolate each cell from the same origin so reversing a swipe is continuous.
                Box(
                    Modifier.offset {
                            IntOffset((5.dp + segment * indicator * scale).roundToPx(), 0)
                        }
                        .width(cell)
                        .padding(vertical = 4.dp)
                        .fillMaxHeight()
                        .clip(capsule)
                        .background(Color.Black.copy((if (p.dark) .45f else .077f) * scale))
                )
                repeat(count) { i ->
                    val color by
                        animateColorAsState(
                            if (tab == i) p.accent else p.text,
                            tween(190),
                            label = "tab color",
                        )
                    val interaction =
                        if (scale > .9f)
                            Modifier.semantics { selected = tab == i }.press { select(i) }
                        else Modifier.clearAndSetSemantics {}
                    Box(
                        Modifier.offset(x = 5.dp + segment * i * scale)
                            .width(cell)
                            .fillMaxHeight()
                            .graphicsLayer { alpha = if (tab == i) 1f else titles }
                            .then(interaction),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(Modifier.offset(y = -labelOffset * titles)) {
                            Symbol(tabIcons[i], 26, color)
                        }
                        Label(
                            tabNames[i],
                            10,
                            color,
                            medium,
                            Modifier.offset(y = 13.dp).graphicsLayer { alpha = titles },
                        )
                    }
                }
                if (scale <= .9f) {
                    Box(
                        Modifier.fillMaxSize()
                            .semantics { contentDescription = "展开导航" }
                            .press { dock.expand() }
                    )
                }
            }
        }
    }
}
