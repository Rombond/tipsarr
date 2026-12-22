package com.brebond.tipsarr.core.support

import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Test

/** The split-layout geometry shared by the hybrid pane and the Requests split: where the boundary falls. */
class SplitGeometryTest {
    @Test
    fun `no hinge splits the window in half`() {
        val g = splitGeometry(windowWidth = 1000.dp, containerLeft = 0.dp, containerWidth = 1000.dp, hinge = null)
        assertEquals(500.dp, g.listWidth)
        assertEquals(0.dp, g.gap)
        assertEquals(500.dp, g.detailWidth)
    }

    @Test
    fun `the boundary is the middle of the window, not of the content area`() {
        // A 200 dp rail: the content area is [200, 1000]. The window middle is 500, so the list is [200, 500] = 300
        // wide and the detail [500, 1000] = 500 wide. The content area's own middle (600) would give 400/400.
        val g = splitGeometry(windowWidth = 1000.dp, containerLeft = 200.dp, containerWidth = 800.dp, hinge = null)
        assertEquals(300.dp, g.listWidth)
        assertEquals(0.dp, g.gap)
        assertEquals(500.dp, g.detailWidth)
    }

    @Test
    fun `a hinge puts the boundary on the fold and the gap on the fold width`() {
        val g = splitGeometry(windowWidth = 1000.dp, containerLeft = 0.dp, containerWidth = 1000.dp, hinge = Hinge(400.dp, 420.dp))
        assertEquals(400.dp, g.listWidth)
        assertEquals(20.dp, g.gap)
        assertEquals(580.dp, g.detailWidth)
    }

    @Test
    fun `a hinge right of the rail still measures the list from the rail`() {
        // The 96 dp rail ends at 96, the fold starts at 400: the list is [96, 400] = 304 wide, then the 20 dp gap.
        val g = splitGeometry(windowWidth = 1000.dp, containerLeft = 96.dp, containerWidth = 904.dp, hinge = Hinge(400.dp, 420.dp))
        assertEquals(304.dp, g.listWidth)
        assertEquals(20.dp, g.gap)
        assertEquals(580.dp, g.detailWidth)
    }

    @Test
    fun `the three columns add up to the container width`() {
        val g = splitGeometry(windowWidth = 1000.dp, containerLeft = 96.dp, containerWidth = 904.dp, hinge = Hinge(400.dp, 420.dp))
        assertEquals(904.dp, g.listWidth + g.gap + g.detailWidth)
    }

    @Test
    fun `a fold under the rail clamps the list to zero and never goes negative`() {
        // The fold sits entirely under the 500 dp rail: the list is clamped to 0, the detail takes the rest.
        val g = splitGeometry(windowWidth = 1000.dp, containerLeft = 500.dp, containerWidth = 500.dp, hinge = Hinge(100.dp, 120.dp))
        assertEquals(0.dp, g.listWidth)
        assertEquals(20.dp, g.gap)
        assertEquals(480.dp, g.detailWidth)
    }
}