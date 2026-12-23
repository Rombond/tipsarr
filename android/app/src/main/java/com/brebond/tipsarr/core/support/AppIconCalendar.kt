package com.brebond.tipsarr.core.support

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.time.LocalDate

/**
 * The icon of the day for the automatic app icon: a themed one on the big days of the phone's region, else none (the standard icon).
 * `res/raw/icon_calendar.json` is built by `design/icon/build-calendar.mjs`; the iOS app reads the same file with the same rules.
 */
@Serializable
data class AppIconCalendar(
    /** By priority: the first one that matches wins. */
    val events: List<Event>,
) {
    /**
     * `id`: kept in the person's choices and in the strings (`m_icon_event_<id>`). `icons`: theme ids (as in `design/icon/themes`),
     * the default one then the suggestions. `in`: regions that show it, null for all of them except `notIn`.
     * `dates`: first and last day, both included.
     */
    @Serializable
    data class Event(val id: String, val icons: List<String>, val `in`: List<String>? = null, val notIn: List<String> = emptyList(), val dates: List<List<String>>)

    data class Upcoming(val event: Event, val first: LocalDate, val last: LocalDate)

    /** The event of the day, null on an ordinary day (standard icon). */
    fun event(date: LocalDate, region: String): Event? {
        val today = date.toString() // ISO dates compare as text.
        return eventsIn(region).firstOrNull { event -> event.dates.any { (from, to) -> today in from..to } }
    }

    /** The region's events with their next dates, soonest first. */
    fun upcoming(from: LocalDate, region: String): List<Upcoming> = eventsIn(region).mapNotNull { event ->
        event.dates.map { (first, last) -> Upcoming(event, LocalDate.parse(first), LocalDate.parse(last)) }.firstOrNull { it.last >= from }
    }.sortedWith(compareBy({ it.first }, { it.last }))

    private fun eventsIn(region: String) = events.filter { (it.`in` == null || region in it.`in`) && region !in it.notIn }

    companion object {
        fun parse(json: String): AppIconCalendar = Json.decodeFromString(serializer(), json)
    }
}
