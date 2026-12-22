package com.brebond.tipsarr

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.brebond.tipsarr.core.navigation.DetailPane
import com.brebond.tipsarr.core.navigation.LocalDetailPane
import com.brebond.tipsarr.core.support.rememberVerticalHinge
import com.brebond.tipsarr.core.support.splitGeometry

/**
 * The hybrid list + detail split (iOS `HybridSplitView`): the tab's [list] fills the window until a title is picked,
 * which opens in a [detail] column beside it, growing over 300 ms (ease-in-out). [splitGeometry] puts the boundary at
 * the middle of the window, or on the fold when one separates the halves, measuring the content area's offset in
 * window coordinates so the hybrid and the Requests split agree on where it falls. The detail is laid out at its
 * final width, start-aligned, inside the clipped column, so it never reflows mid-animation. Expanded, the detail
 * covers the list, which keeps its split width (a zero-width lazy grid would crash and lose its scroll) and is hidden
 * from touch and from accessibility while covered. Entering the composition with a title already open (unfolding,
 * rotation) starts at the final width instead of growing from 0. The list is never recreated, so it keeps its scroll
 * position; the pane reveals the picked item once the width animation settles (iOS `listSettled`).
 */
@Composable
fun HybridSplit(
    pane: DetailPane,
    modifier: Modifier = Modifier,
    list: @Composable () -> Unit,
    detail: @Composable () -> Unit,
) {
    val hinge = rememberVerticalHinge()
    val density = LocalDensity.current
    // The content area's x offset in the window (the navigation rail's width). The boundary is the middle of the
    // window and the hinge is in window coordinates, so the split is measured from the window, not right of the rail.
    var containerLeft by remember { mutableStateOf(0.dp) }
    BoxWithConstraints(modifier.onGloballyPositioned { containerLeft = with(density) { it.positionInWindow().x.toDp() } }) {
        val containerWidth = maxWidth
        val split = splitGeometry(containerLeft + containerWidth, containerLeft, containerWidth, hinge)
        val hasContent = pane.content != null
        // Target widths. The list keeps its split width once a title is picked (never 0, so the lazy grid behind the
        // expanded pane neither crashes nor loses its scroll); the detail takes the fold gap's remainder, or the whole
        // window when expanded to cover the list.
        val listTarget = if (hasContent) split.listWidth else containerWidth
        val detailTarget = when {
            hasContent && pane.expanded -> containerWidth
            hasContent -> split.detailWidth
            else -> 0.dp
        }
        // Animate both columns, initialised at the target so entering with a title already open (unfolding, rotation)
        // starts at the final width instead of growing from 0.
        val listWidth = remember { Animatable(listTarget.value) }
        val detailWidth = remember { Animatable(detailTarget.value) }
        LaunchedEffect(listTarget, detailTarget) {
            listWidth.animateTo(listTarget.value, tween(300))
            detailWidth.animateTo(detailTarget.value, tween(300))
            pane.listSettled()
        }
        // The pane local is provided only inside the split (iOS provides it here and clears it elsewhere), so screens
        // outside the hybrid never see it.
        CompositionLocalProvider(LocalDetailPane provides pane) {
            Box(Modifier.fillMaxSize()) {
                // The list: full width with no title, its split width once one is picked. Expanded, the detail covers
                // it, so it is hidden from touch and from accessibility while covered.
                val covered = pane.expanded && hasContent
                Box(
                    Modifier
                        .fillMaxHeight()
                        .width(listWidth.value.dp)
                        .align(Alignment.TopStart)
                        .then(if (covered) Modifier.blockTouch().semantics { hideFromAccessibility() } else Modifier),
                ) {
                    list()
                }
                // The detail column, clipped to its animated width; the detail inside is laid out at its final width,
                // start-aligned, so it never reflows mid-animation.
                Box(
                    Modifier
                        .fillMaxHeight()
                        .width(detailWidth.value.dp)
                        .align(Alignment.TopEnd)
                        .clipToBounds(),
                ) {
                    Box(Modifier.requiredWidth(detailTarget).fillMaxHeight().align(Alignment.TopStart)) {
                        if (hasContent) detail()
                    }
                }
            }
        }
    }
}

/** Absorbs every pointer event so a list covered by the expanded pane takes no touch. */
private fun Modifier.blockTouch(): Modifier = pointerInput(Unit) {
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false)
        down.consume()
        do {
            val event = awaitPointerEvent()
            event.changes.forEach { it.consume() }
        } while (event.changes.any { it.pressed })
    }
}