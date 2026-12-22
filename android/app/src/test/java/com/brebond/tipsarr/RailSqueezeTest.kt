package com.brebond.tipsarr

import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The rail/split squeeze rules: below 1200 dp of window width, a split on screen draws the rail collapsed
 * without its menu button (the choice itself is untouched — the rule takes no choice), and the Requests split
 * reads the window minus the collapsed rail instead of the content an expanded rail would leave. */
class RailSqueezeTest {
    @Test
    fun `each split squeezes the rail below 1200 dp`() {
        // The 841 dp Fold: any of the three splits on screen leaves the expanded rail no room to expand.
        assertTrue(railSqueezed(841.dp, settingsSplit = true, requestsSplit = false, hybridOpen = false))
        assertTrue(railSqueezed(841.dp, settingsSplit = false, requestsSplit = true, hybridOpen = false))
        assertTrue(railSqueezed(841.dp, settingsSplit = false, requestsSplit = false, hybridOpen = true))
        assertTrue(railSqueezed(1199.dp, settingsSplit = true, requestsSplit = false, hybridOpen = false))
        assertTrue(railSqueezed(1199.dp, settingsSplit = false, requestsSplit = true, hybridOpen = false))
        assertTrue(railSqueezed(1199.dp, settingsSplit = false, requestsSplit = false, hybridOpen = true))
    }

    @Test
    fun `from 1200 dp the choice rules even with a split on screen`() {
        assertFalse(railSqueezed(1200.dp, settingsSplit = true, requestsSplit = false, hybridOpen = false))
        assertFalse(railSqueezed(1200.dp, settingsSplit = false, requestsSplit = true, hybridOpen = false))
        assertFalse(railSqueezed(1200.dp, settingsSplit = false, requestsSplit = false, hybridOpen = true))
        assertFalse(railSqueezed(1280.dp, settingsSplit = true, requestsSplit = true, hybridOpen = true))
    }

    @Test
    fun `an empty stack leaves the rail to the choice`() {
        // The hybrid with an empty stack keeps the list alone in its split: nothing beside it, no squeeze.
        assertFalse(railSqueezed(841.dp, settingsSplit = false, requestsSplit = false, hybridOpen = false))
        assertFalse(railSqueezed(1199.dp, settingsSplit = false, requestsSplit = false, hybridOpen = false))
    }

    @Test
    fun `Teasers and phone widths are never squeezed`() {
        // Teasers fills the window and never puts a split on screen; below 600 dp there is no rail at all.
        assertFalse(railSqueezed(841.dp, settingsSplit = false, requestsSplit = false, hybridOpen = false))
        assertFalse(railSqueezed(360.dp, settingsSplit = false, requestsSplit = false, hybridOpen = false))
        assertFalse(railSqueezed(599.dp, settingsSplit = false, requestsSplit = false, hybridOpen = false))
    }

    @Test
    fun `below 1200 dp the Requests split reads the window minus the collapsed rail`() {
        // The expanded rail would leave 601 dp of content at 841 dp; the split reads 841 - 96 = 745 instead.
        assertEquals(745.dp, splitWidthFor(841.dp, 601.dp))
        assertEquals(1103.dp, splitWidthFor(1199.dp, 863.dp))
        // 796 dp is the narrowest window that still splits: 796 - 96 = 700.
        assertEquals(700.dp, splitWidthFor(796.dp, 556.dp))
        assertEquals(699.dp, splitWidthFor(795.dp, 555.dp))
    }

    @Test
    fun `from 1200 dp the Requests split reads the measured content width`() {
        assertEquals(900.dp, splitWidthFor(1200.dp, 900.dp))
        assertEquals(1040.dp, splitWidthFor(1280.dp, 1040.dp))
    }
}
