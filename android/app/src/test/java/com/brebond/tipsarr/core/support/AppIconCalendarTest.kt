package com.brebond.tipsarr.core.support

import com.brebond.tipsarr.features.settings.AppIconChoice
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File
import java.time.LocalDate

class AppIconCalendarTest {
    private val calendar = AppIconCalendar.parse(File("src/main/res/raw/icon_calendar.json").readText())

    private fun icon(date: String, region: String) = calendar.icon(LocalDate.parse(date), region)

    @Test
    fun `the standard icon stays on ordinary days`() {
        listOf("2027-01-02", "2027-02-13", "2027-02-15", "2027-05-10", "2027-08-01", "2026-12-26", "2050-02-01").forEach { assertNull(it, icon(it, "FR")) }
    }

    @Test
    fun `a themed icon shows on its day, Christmas for a few`() {
        assertEquals("new_year", icon("2027-01-01", "FR"))
        assertEquals("valentine", icon("2027-02-14", "FR"))
        assertEquals("easter_bunny", icon("2027-03-28", "US"))
        assertEquals("christmas", icon("2026-12-22", "FR"))
        assertEquals("christmas", icon("2026-12-25", "FR"))
    }

    @Test
    fun `events stay in their regions`() {
        assertEquals("bastille_day", icon("2027-07-14", "FR"))
        assertNull(icon("2027-07-14", "US"))
        assertEquals("ramadan", icon("2027-02-08", "MA"))
        assertNull(icon("2026-12-24", "MA"))
        assertNull(icon("2027-06-28", "RU"))
    }

    @Test
    fun `first day of each season, swapped in the south`() {
        assertEquals("spring", icon("2027-03-20", "FR"))
        assertEquals("summer", icon("2027-06-21", "FR"))
        assertEquals("autumn", icon("2027-09-23", "FR"))
        assertEquals("winter", icon("2026-12-21", "FR"))
        assertEquals("winter", icon("2027-06-21", "AU"))
        assertNull(icon("2027-06-22", "FR"))
    }

    @Test
    fun `every icon of the calendar exists in the app`() {
        calendar.events.forEach { assertNotNull(it.icon, AppIconChoice.ofTheme(it.icon)) }
    }
}
