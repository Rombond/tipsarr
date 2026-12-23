package com.brebond.tipsarr.core.support

import com.brebond.tipsarr.features.settings.AppIconChoice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test
import java.io.File
import java.time.LocalDate

class AppIconCalendarTest {
    private val calendar = AppIconCalendar.parse(File("src/main/res/raw/icon_calendar.json").readText())

    private fun icon(date: String, region: String) = calendar.icon(LocalDate.parse(date), region)

    @Test
    fun `holidays win over the season, first and last day included`() {
        assertEquals("christmas_tree", icon("2026-12-14", "FR"))
        assertEquals("christmas", icon("2026-12-15", "FR"))
        assertEquals("christmas", icon("2026-12-26", "FR"))
        assertEquals("new_year", icon("2027-01-02", "FR"))
        assertEquals("easter_bunny", icon("2027-03-28", "US"))
    }

    @Test
    fun `a short event wins over the long one around it`() {
        assertEquals("pride", icon("2027-06-18", "FR"))
        assertEquals("music_day", icon("2027-06-21", "FR"))
    }

    @Test
    fun `events stay in their regions`() {
        assertEquals("bastille_day", icon("2027-07-14", "FR"))
        assertEquals("summer", icon("2027-07-14", "US"))
        assertEquals("ramadan", icon("2027-02-14", "MA"))
        assertEquals("winter", icon("2026-12-24", "MA"))
        assertEquals("summer", icon("2027-06-25", "RU"))
    }

    @Test
    fun `seasons between events, swapped in the south, and winter across the new year`() {
        assertEquals("winter", icon("2027-01-20", "FR"))
        assertEquals("summer", icon("2027-01-20", "AU"))
        assertEquals("spring", icon("2027-05-10", ""))
        assertEquals("autumn", icon("2050-10-01", "FR"))
    }

    @Test
    fun `every icon of the calendar exists in the app`() {
        (calendar.events.map { it.icon } + calendar.seasons.map { it[1] }).forEach { assertNotNull(it, AppIconChoice.ofTheme(it)) }
    }
}
