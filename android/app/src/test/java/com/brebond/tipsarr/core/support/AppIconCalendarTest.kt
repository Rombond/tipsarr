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

    private fun icon(date: String, region: String) = calendar.event(LocalDate.parse(date), region)?.icons?.first()

    @Test
    fun `the standard icon stays on ordinary days`() {
        listOf("2027-01-02", "2027-02-13", "2027-02-15", "2027-05-10", "2027-08-01", "2026-11-30", "2050-02-01").forEach { assertNull(it, icon(it, "FR")) }
    }

    @Test
    fun `a themed icon shows on its day, Christmas all December`() {
        assertEquals("new_year", icon("2027-01-01", "FR"))
        assertEquals("valentine", icon("2027-02-14", "FR"))
        assertEquals("easter_bunny", icon("2027-03-28", "US"))
        assertEquals("christmas_tree", icon("2026-12-01", "FR"))
        assertEquals("christmas_tree", icon("2026-12-14", "FR"))
        assertEquals("christmas", icon("2026-12-15", "FR"))
        assertEquals("christmas", icon("2026-12-31", "FR"))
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
    fun `upcoming events are the region's, soonest first, one that is on included`() {
        val events = calendar.upcoming(LocalDate.parse("2026-12-24"), "FR")
        assertEquals(listOf("christmas", "new_year", "epiphany"), events.take(3).map { it.event.id })
        assertEquals(LocalDate.parse("2027-07-14"), events.first { it.event.id == "bastille_day" }.first)
        assertEquals(events.size, events.distinctBy { it.event.id }.size)
        assertNull(events.firstOrNull { it.event.id == "ramadan" })
    }

    @Test
    fun `every icon of the calendar exists in the app`() {
        calendar.events.flatMap { it.icons }.forEach { assertNotNull(it, AppIconChoice.ofTheme(it)) }
    }
}
