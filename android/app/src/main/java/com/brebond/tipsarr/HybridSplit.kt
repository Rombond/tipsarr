package com.brebond.tipsarr

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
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
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/**
 * The hybrid list + detail split (iOS `HybridSplitView`): the tab's [list] fills the window until a title is picked,
 * which opens in a [detail] column beside it, the two columns moving together over 300 ms (ease-in-out).
 * [splitGeometry] puts the boundary at the middle of the window, or on the fold when one separates the halves,
 * measuring the content area's offset in window coordinates so the hybrid and the Requests split agree on where it
 * falls. The detail is laid out at its final width, start-aligned, inside the clipped column, so it never reflows
 * mid-animation. Only the content's presence and the pane's expansion animate; the frames before the container is
 * measured and moves of its size, the hinge or the rail snap, and a snap never tells the pane the list settled.
 * Expanded, the detail covers the list, which keeps its split width (a zero-width lazy grid would crash and lose
 * its scroll) and is hidden from accessibility while covered; an empty pointer input on the detail column stops the
 * hit test from reaching the list under it, so the covered list takes no touch and nothing is taken from the
 * detail's own events. Entering the composition with a
 * title already open (unfolding, rotation) starts at the final width instead of growing from 0. The list is never
 * recreated, so it keeps its scroll position; the pane reveals the picked item once the width animation settles
 * (iOS `listSettled`).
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
    // The container has been laid out at least once: before that the targets below come from a 0 offset and must
    // snap rather than animate (see the effect).
    var measured by remember { mutableStateOf(false) }
    BoxWithConstraints(modifier.onGloballyPositioned {
        containerLeft = with(density) { it.positionInWindow().x.toDp() }
        measured = true
    }) {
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
        // The two columns animate together — both started at once, 300 ms, no hole between them — initialised at
        // the target so entering with a title already open (unfolding, rotation) starts at the final width instead
        // of growing from 0.
        val listWidth = remember { Animatable(listTarget.value) }
        val detailWidth = remember { Animatable(detailTarget.value) }
        // Animate only when the content's presence or the expansion changes; snap when only the container size,
        // the hinge or the rail width moved (and on the frames before the container is measured), so a resize
        // never animates. The pane is told the list settled only after a real animation: a snap must not trigger
        // a reveal or a restore scroll.
        val animatedFor = remember { mutableStateOf<Pair<Boolean, Boolean>?>(null) }
        LaunchedEffect(listTarget, detailTarget, measured) {
            if (!measured) return@LaunchedEffect
            val now = hasContent to pane.expanded
            val before = animatedFor.value
            if (before == null || before == now) {
                animatedFor.value = now
                listWidth.snapTo(listTarget.value)
                detailWidth.snapTo(detailTarget.value)
            } else {
                coroutineScope {
                    launch { listWidth.animateTo(listTarget.value, tween(300)) }
                    launch { detailWidth.animateTo(detailTarget.value, tween(300)) }
                }
                // Record the state only once the animation has run to the end: a restart mid-animation (the
                // container size or the rail width moved) must still see the state the animation started from,
                // so it animates on and settles instead of snapping and losing the reveal or restore.
                animatedFor.value = now
                pane.listSettled()
            }
        }
        // The pane local is provided only inside the split (iOS provides it here and clears it elsewhere), so screens
        // outside the hybrid never see it.
        CompositionLocalProvider(LocalDetailPane provides pane) {
            Box(Modifier.fillMaxSize()) {
                // The list: full width with no title, its split width once one is picked. Expanded, the detail covers
                // it, so it is hidden from accessibility while covered (the detail column's pointer input keeps the
                // hit test from reaching it).
                val covered = pane.expanded && hasContent
                Box(
                    Modifier
                        .fillMaxHeight()
                        .width(listWidth.value.dp)
                        .align(Alignment.TopStart)
                        .then(if (covered) Modifier.semantics { hideFromAccessibility() } else Modifier),
                ) {
                    list()
                }
                // The detail column, clipped to its animated width; the detail inside is laid out at its final width,
                // start-aligned, so it never reflows mid-animation. Expanded, it covers the list: a pointer input
                // node on the column stops the hit test from reaching the list under it, so the covered list takes
                // no touch. It consumes nothing, so the detail's own taps and drags are untouched.
                Box(
                    Modifier
                        .fillMaxHeight()
                        .width(detailWidth.value.dp)
                        .align(Alignment.TopEnd)
                        .clipToBounds()
                        .then(if (covered) Modifier.pointerInput(Unit) {} else Modifier),
                ) {
                    Box(Modifier.requiredWidth(detailTarget).fillMaxHeight().align(Alignment.TopStart)) {
                        if (hasContent) detail()
                    }
                }
            }
        }
    }
}
