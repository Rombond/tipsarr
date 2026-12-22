package com.brebond.tipsarr.core.navigation

import com.brebond.tipsarr.core.api.MediaType
import com.brebond.tipsarr.features.detail.MediaRoute
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** The hybrid pane's state machine: pick, replace, close, expansion, and the ticks the list scrolls on. */
class DetailPaneTest {
    private val movie = MediaRoute(MediaType.Movie, 603, "Fargo")
    private val show = MediaRoute(MediaType.Tv, 1396, "Breaking Bad")

    @Test fun startsEmpty() {
        val pane = DetailPane()
        assertNull(pane.content)
        assertTrue(pane.listAtFullWidth)
    }

    @Test fun startsOpenWithTheGivenRoute() {
        val pane = DetailPane(movie)
        assertSame(movie, pane.content)
        assertFalse(pane.listAtFullWidth) // the list is at its split width, not the full width
    }

    @Test fun pickOpensThePaneWithoutRevealing() {
        val pane = DetailPane()
        pane.open(movie)
        assertSame(movie, pane.content)
        assertFalse(pane.listAtFullWidth)
        assertEquals(0, pane.revealTick) // the list settles at half width first; the reveal happens there
    }

    @Test fun replaceRevealsImmediately() {
        val pane = DetailPane()
        pane.open(movie)
        pane.open(show)
        assertSame(show, pane.content)
        assertEquals(1, pane.revealTick) // a title was already open at half width, so nothing will settle
    }

    @Test fun closeGivesTheWidthBackAndResetsExpansion() {
        val pane = DetailPane()
        pane.open(movie)
        pane.expanded = true
        pane.close()
        assertNull(pane.content)
        assertFalse(pane.expanded)
        assertFalse(pane.listAtFullWidth) // the restore tick comes from listSettled when the width animation ends
    }

    @Test fun listSettledRevealsThePickedTitle() {
        val pane = DetailPane()
        pane.open(movie)
        pane.listSettled()
        assertEquals(1, pane.revealTick)
        assertEquals(0, pane.restoreTick)
    }

    @Test fun listSettledDoesNotRevealAnExpandedPane() {
        val pane = DetailPane()
        pane.open(movie)
        pane.expanded = true
        pane.listSettled()
        assertEquals(0, pane.revealTick)
    }

    @Test fun listSettledRestoresTheListAfterClose() {
        val pane = DetailPane()
        pane.open(movie)
        pane.listSettled() // revealed at half width
        pane.close()
        pane.listSettled() // back at full width with nothing open
        assertEquals(1, pane.revealTick)
        assertEquals(1, pane.restoreTick)
        assertTrue(pane.listAtFullWidth)
    }

    @Test fun listSettledAtFullWidthWithoutAPickDoesNothing() {
        val pane = DetailPane()
        pane.listSettled()
        assertEquals(0, pane.revealTick)
        assertEquals(0, pane.restoreTick)
    }

    @Test fun tapInChoosesWhichScrollViewReveals() {
        val pane = DetailPane()
        val first = PaneScrollMemory()
        pane.tapIn(first)
        pane.open(movie)
        assertSame(first, pane.pickedIn)
    }

    @Test fun tapInIsConsumedByOneOpen() {
        val pane = DetailPane()
        pane.tapIn(PaneScrollMemory())
        pane.open(movie)
        assertNotNull(pane.pickedIn)
        pane.open(show) // no new tap: the pick is unclaimed again
        assertNull(pane.pickedIn)
    }

    @Test fun claimRevealOnlyFillsAnUnclaimedPick() {
        val pane = DetailPane()
        val first = PaneScrollMemory()
        val second = PaneScrollMemory()
        pane.open(movie) // no tap (a fold hand-over, a deep link): the reveal is unclaimed
        assertNull(pane.pickedIn)
        pane.claimReveal(first)
        assertSame(first, pane.pickedIn)
        pane.claimReveal(second) // the first claim stands
        assertSame(first, pane.pickedIn)
    }
}