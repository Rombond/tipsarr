package com.brebond.tipsarr.core.navigation

import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.staticCompositionLocalOf
import com.brebond.tipsarr.Screen
import com.brebond.tipsarr.features.detail.MediaRoute

/**
 * The detail column of the two-column hybrid layout (Discover and Library on an unfolded screen in landscape): a list
 * on the left fills the screen until a title is picked, which opens in the right column and is replaced by the next
 * pick. It also drives the list beside it: the list remembers where it stood while it had its full width, the picked
 * poster is revealed once the list has shrunk, and the list goes back where it was when the pane closes. A title is
 * only ever in the pane while the tab's list is showing — Profile and Settings, which take the whole width, clear it
 * (see [showsHybridPane]).
 */
class DetailPane(initialContent: MediaRoute? = null) {
    /** The title shown in the pane, or null when the list has the whole width. A pane created for a tab that
     * already shows a title starts with it, so the hybrid opens at its final width instead of animating it open. */
    var content: MediaRoute? by mutableStateOf(initialContent)
        private set

    /** The pane expanded to the whole window: the list column hides while it is. */
    var expanded: Boolean by mutableStateOf(false)

    /** Bumped each time the list beside the pane settles at its half width with a title picked: the scroll views then
     * reveal the picked poster. */
    var revealTick: Int by mutableStateOf(0)
        private set

    /** Bumped when the list is back at full width after the pane closed: its scroll views return where they stood. */
    var restoreTick: Int by mutableStateOf(0)
        private set

    /** The list has its full width and no title open: only then do its scroll views remember where they stand, so
     * closing the pane goes back to where they stood before the first pick, not to a half-width position. */
    var listAtFullWidth: Boolean by mutableStateOf(initialContent == null)
        private set

    /** The scroll view the picked title was tapped in: only that one reveals it, even when the title also shows in an
     * earlier rail (a title can appear in two rails). Set by [tapIn], consumed by [open]. */
    var pickedIn: PaneScrollMemory? = null
        private set

    /** The scroll view recorded as the tap target for the next [open]; consumed there. */
    private var tappedIn: PaneScrollMemory? = null

    /** Record that the next title is picked in [memory]'s scroll view (its poster was tapped), so that scroll view —
     * not merely the first one holding the title — reveals it once the list has settled. */
    fun tapIn(memory: PaneScrollMemory) {
        tappedIn = memory
    }

    /** Show [route] in the pane. The scroll view it was tapped in takes the reveal once the list has settled; a title
     * already open at half width reveals now, since nothing will settle. */
    fun open(route: MediaRoute) {
        val wasOpen = content != null
        listAtFullWidth = false
        pickedIn = tappedIn
        tappedIn = null
        content = route
        if (wasOpen && !expanded) revealTick++
    }

    /** Close the pane and give the list its full width back. */
    fun close() {
        content = null
        expanded = false
        tappedIn = null
    }

    /** Fallback for an open with no tap (a fold hand-over, a deep link): the first scroll view holding the title
     * claims the reveal, so a title in two rails is still only revealed once. */
    fun claimReveal(memory: PaneScrollMemory) {
        if (pickedIn == null) pickedIn = memory
    }

    /** Called when the list column's width animation ends: reveal the picked title, or restore the list once it is
     * back at full width with nothing open. */
    fun listSettled() {
        if (content != null) {
            if (!expanded) revealTick++
        } else if (!listAtFullWidth) {
            restoreTick++
            listAtFullWidth = true
        }
    }
}

/** Where one scroll view of the hybrid list stood, so it can be put back when the pane closes. */
class PaneScrollMemory {
    var savedIndex: Int = 0
    var savedOffset: Int = 0

    /** The page item this scroll view sits at when it is nested inside a page (a rail inside "For you"): the page's
     * [showNested] uses it to bring the whole scroll view into view after a pick inside it. */
    var itemIndex: Int = -1

    /** Scrolls the container around this scroll view (the page around a rail) the least that shows the whole of it.
     * Set by the container; called by the nested view once it has revealed the picked poster. */
    var showNested: (suspend (PaneScrollMemory) -> Unit)? = null
}

/** The pane of the tab being shown, or null when the current layout has no pane (the hybrid is only for Discover and
 * Library on a wide unfolded screen). */
val LocalDetailPane = staticCompositionLocalOf<DetailPane?> { null }

/**
 * Whether the hybrid pane shows for a tab's stack: the tab's root is a title (so there is a list beside the pane) and
 * nothing above it takes the whole width. Profile and Settings do; a pushed title, person or genre does not.
 */
fun showsHybridPane(stack: List<Screen>): Boolean =
    stack.firstOrNull() is Screen.Title && stack.none { it is Screen.Profile || it is Screen.Settings }

/** One visible item of a lazy scroll view, reduced to what the reveal needs: its main-axis offset and size in px. */
private data class PaneItem(val offset: Int, val size: Int)

/** The scroll operations a lazy list or grid exposes to the pane, so [PaneScrollEffectShared] serves both overloads. */
private class PaneScrollOps(
    val scrollable: ScrollableState,
    val position: () -> Pair<Int, Int>,
    val itemAt: (Int) -> PaneItem?,
    val viewportStart: () -> Int,
    val viewportEnd: () -> Int,
    val scrollToItem: suspend (Int, Int) -> Unit,
)

/**
 * Keeps a scroll view of the hybrid list in step with the pane: it remembers where it stood while the list had its
 * full width, reveals the picked poster once the list has settled, and returns there when the pane closes. [findIndex]
 * maps the picked title to this scroll view's item index (the index in the laid-out list, headers included), or null
 * when the title is not in it. [memory] is this scroll view's saved position and reveal identity; the view that holds
 * the picked poster records itself with [DetailPane.tapIn] so the right one reveals. The list is not rebuilt or
 * re-fetched — the reveal scrolls the existing state. [outer] is the scroll view around this one (the page around a
 * rail): once this view has revealed the pick, the page scrolls the least that shows the whole of it.
 */
@Composable
fun PaneScrollEffect(state: LazyListState, findIndex: (MediaRoute) -> Int?, memory: PaneScrollMemory, outer: PaneScrollMemory? = null) {
    val pane = LocalDetailPane.current ?: return
    val ops = remember(state) { listOps(state) }
    PaneScrollEffectShared(pane, memory, findIndex, ops, outer)
}

private fun listOps(state: LazyListState) = PaneScrollOps(
    scrollable = state,
    position = { state.firstVisibleItemIndex to state.firstVisibleItemScrollOffset },
    itemAt = { index -> state.layoutInfo.visibleItemsInfo.firstOrNull { it.index == index }?.let { PaneItem(it.offset, it.size) } },
    viewportStart = { state.layoutInfo.viewportStartOffset },
    viewportEnd = { state.layoutInfo.viewportEndOffset },
    scrollToItem = { index, offset -> state.scrollToItem(index, offset) },
)

/** The least scroll of [state] that shows the item at [index] fully: nothing when it already is. Used by a page's
 * [PaneScrollMemory.showNested] to bring a nested rail into view after a pick inside it. */
suspend fun revealItem(state: LazyListState, index: Int) {
    val ops = listOps(state)
    val item = ops.itemAt(index)
    if (item == null) {
        ops.scrollToItem(index, 0)
        ops.itemAt(index)?.let { revealBy(it, ops) }
    } else {
        revealBy(item, ops)
    }
}

/** The [PaneScrollEffect] overload for a grid: the same remember, reveal and restore over [LazyGridState]. The grid's
 * main axis is vertical, so the item offset and size are taken from its y component. */
@Composable
fun PaneScrollEffect(state: LazyGridState, findIndex: (MediaRoute) -> Int?, memory: PaneScrollMemory, outer: PaneScrollMemory? = null) {
    val pane = LocalDetailPane.current ?: return
    val ops = remember(state) {
        PaneScrollOps(
            scrollable = state,
            position = { state.firstVisibleItemIndex to state.firstVisibleItemScrollOffset },
            itemAt = { index -> state.layoutInfo.visibleItemsInfo.firstOrNull { it.index == index }?.let { PaneItem(it.offset.y, it.size.height) } },
            viewportStart = { state.layoutInfo.viewportStartOffset },
            viewportEnd = { state.layoutInfo.viewportEndOffset },
            scrollToItem = { index, offset -> state.scrollToItem(index, offset) },
        )
    }
    PaneScrollEffectShared(pane, memory, findIndex, ops, null)
}

/** The remember / reveal / restore orchestration shared by the list and grid [PaneScrollEffect]s. The ticks are only
 * reacted to on change, never on first composition, so entering with a title already open does not scroll. */
@Composable
private fun PaneScrollEffectShared(
    pane: DetailPane,
    memory: PaneScrollMemory,
    findIndex: (MediaRoute) -> Int?,
    ops: PaneScrollOps,
    outer: PaneScrollMemory?,
) {
    val currentFind by rememberUpdatedState(findIndex)
    LaunchedEffect(pane, ops) {
        snapshotFlow { ops.position() }.collect { (index, offset) ->
            if (pane.listAtFullWidth) {
                memory.savedIndex = index
                memory.savedOffset = offset
            }
        }
    }
    var seenReveal by remember { mutableStateOf(pane.revealTick) }
    LaunchedEffect(pane.revealTick) {
        if (pane.revealTick == seenReveal) return@LaunchedEffect
        seenReveal = pane.revealTick
        val route = pane.content ?: return@LaunchedEffect
        val index = currentFind(route) ?: return@LaunchedEffect
        if (pane.pickedIn == null || pane.pickedIn === memory) {
            pane.claimReveal(memory)
            val item = ops.itemAt(index)
            if (item == null) {
                // Not laid out: bring it to the top, then correct by whatever is still missing (a tall item, padding).
                ops.scrollToItem(index, 0)
                ops.itemAt(index)?.let { revealBy(it, ops) }
            } else {
                revealBy(item, ops)
            }
            // The container around this view (the page around a rail) scrolls the least that shows the whole of it.
            outer?.showNested?.invoke(memory)
        }
    }
    var seenRestore by remember { mutableStateOf(pane.restoreTick) }
    LaunchedEffect(pane.restoreTick) {
        if (pane.restoreTick == seenRestore) return@LaunchedEffect
        seenRestore = pane.restoreTick
        ops.scrollToItem(memory.savedIndex, memory.savedOffset)
    }
}

/** The least scroll that shows [item] fully: nothing when it already is, else [animateScrollBy] by the amount missing
 * past the viewport edge (down when below, up when above). */
private suspend fun revealBy(item: PaneItem, ops: PaneScrollOps) {
    val start = ops.viewportStart()
    val end = ops.viewportEnd()
    val itemEnd = item.offset + item.size
    val missing = when {
        item.offset < start -> item.offset - start
        itemEnd > end -> itemEnd - end
        else -> 0
    }
    if (missing != 0) ops.scrollable.animateScrollBy(missing.toFloat())
}
