package com.reported.nativeandroid.screens

import android.os.Build
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import com.reported.nativeandroid.app.ShellMenuIcon
import kotlin.math.roundToInt

internal fun LazyListState.toolbarScrollOffset(): Int =
    if (firstVisibleItemIndex > 0) Int.MAX_VALUE else firstVisibleItemScrollOffset

internal val LocalFrostedToolbarIncludesStatusBar = compositionLocalOf { true }

/** The toolbar overlays the scrolling viewport; only its normal height is reserved.
 * The fade grows as content scrolls, so the first row is never obscured at rest.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun FrostedToolbarLayout(
    title: String,
    onOpenMenu: () -> Unit,
    scrollOffset: () -> Int = { 0 },
    enabled: Boolean = true,
    actions: @Composable RowScope.() -> Unit = {},
    content: @Composable (Dp) -> Unit
) {
    if (!enabled) {
        Box(Modifier.fillMaxSize().statusBarsPadding()) { content(0.dp) }
        return
    }

    val density = LocalDensity.current
    val topInsets = if (LocalFrostedToolbarIncludesStatusBar.current) WindowInsets.statusBars.only(WindowInsetsSides.Top) else WindowInsets(0, 0, 0, 0)
    val statusInset = topInsets.asPaddingValues().calculateTopPadding()
    val toolbarHeight = 64.dp + statusInset
    val source = rememberGraphicsLayer()
    val blurred = rememberGraphicsLayer()
    val blurRadius = with(density) { 22.dp.toPx() }
    val canBlur = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
    val blur = remember(blurRadius, canBlur) {
        if (canBlur) BlurEffect(blurRadius, blurRadius, TileMode.Clamp) else null
    }
    val backdrop = MaterialTheme.colorScheme.background

    Box(Modifier.fillMaxSize().background(backdrop)) {
        Box(
            Modifier.fillMaxSize().drawWithContent {
                if (canBlur && scrollOffset() > 0) {
                    source.record {
                        drawRect(backdrop)
                        this@drawWithContent.drawContent()
                    }
                    drawLayer(source)
                } else {
                    drawContent()
                }
            }
        ) { content(toolbarHeight) }

        Canvas(Modifier.align(Alignment.TopCenter).fillMaxWidth().height(toolbarHeight + 30.dp)) {
            val toolbarPx = toolbarHeight.toPx()
            val fade = scrollOffset().toFloat().coerceIn(0f, 30.dp.toPx())
            val height = toolbarPx + fade
            if (height <= 0f || size.width <= 0f) return@Canvas
            val start = ((toolbarPx - 8.dp.toPx()) / height).coerceIn(0f, 1f)
            val span = 1f - start
            val mask = Brush.verticalGradient(
                0f to Color.Black, start to Color.Black,
                (start + span * 0.25f) to Color.Black.copy(alpha = 0.84f),
                (start + span * 0.5f) to Color.Black.copy(alpha = 0.50f),
                (start + span * 0.75f) to Color.Black.copy(alpha = 0.16f),
                1f to Color.Transparent, endY = height
            )
            // Render only the strip behind the toolbar, plus the blur radius.
            // API 31+ uses the GPU blur; older devices retain the same fade with an opaque tint.
            val bounds = Rect(0f, 0f, size.width, height)
            drawIntoCanvas { it.saveLayer(bounds, Paint()) }
            if (canBlur && fade > 0f && source.size.width > 0) {
                blurred.record(size = IntSize(size.width.roundToInt(), (height + blurRadius * 2).roundToInt())) {
                    drawLayer(source)
                }
                blurred.renderEffect = blur
                drawLayer(blurred)
            }
            drawRect(backdrop.copy(alpha = if (canBlur && fade > 0f) 0.72f else 1f), size = Size(size.width, height))
            drawRect(mask, topLeft = Offset.Zero, size = Size(size.width, height), blendMode = BlendMode.DstIn)
            drawIntoCanvas { it.restore() }
        }

        CenterAlignedTopAppBar(
            modifier = Modifier.align(Alignment.TopCenter),
            title = { Text(title, fontWeight = FontWeight.SemiBold, maxLines = 1) },
            windowInsets = topInsets,
            expandedHeight = 64.dp,
            colors = TopAppBarDefaults.topAppBarColors(
                containerColor = Color.Transparent,
                scrolledContainerColor = Color.Transparent,
                navigationIconContentColor = MaterialTheme.colorScheme.onSurface,
                titleContentColor = MaterialTheme.colorScheme.onSurface,
                actionIconContentColor = MaterialTheme.colorScheme.onSurface
            ),
            navigationIcon = { IconButton(onClick = onOpenMenu) { ShellMenuIcon() } },
            actions = actions
        )
    }
}
