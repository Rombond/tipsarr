package com.brebond.tipsarr.core.navigation

import com.brebond.tipsarr.Screen
import com.brebond.tipsarr.core.api.MediaType
import com.brebond.tipsarr.core.api.TipsarrApi
import com.brebond.tipsarr.features.detail.MediaDetailModel
import com.brebond.tipsarr.features.detail.MediaRoute
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The rule that decides whether the hybrid list + detail pane shows for a tab's stack. */
class ShowsHybridPaneTest {
    private fun title() = Screen.Title(MediaDetailModel(MediaRoute(MediaType.Movie, 603, "t"), TipsarrApi("http://localhost")) { error("unused") })

    @Test fun emptyStackHasNoPane() = assertFalse(showsHybridPane(emptyList()))
    @Test fun titleAloneShowsPane() = assertTrue(showsHybridPane(listOf(title())))
    @Test fun pushedTitleKeepsPane() = assertTrue(showsHybridPane(listOf(title(), title())))
    @Test fun profileTakesTheWholeWidth() = assertFalse(showsHybridPane(listOf(title(), Screen.Profile)))
    @Test fun settingsTakeTheWholeWidth() = assertFalse(showsHybridPane(listOf(title(), Screen.Settings)))
    @Test fun nonTitleRootHasNoPane() = assertFalse(showsHybridPane(listOf(Screen.Profile, title())))
}