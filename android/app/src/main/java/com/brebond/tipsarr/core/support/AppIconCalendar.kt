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
    /** `in`: regions that show it, null for all of them except `notIn`. `dates`: first and last day, both included. */
    @Serializable
    data class Event(val icon: String, val `in`: List<String>? = null, val notIn: List<String> = emptyList(), val dates: List<List<String>>)

    /** The theme id of the day (as in `design/icon/themes`), null for the standard icon. */
    fun icon(date: LocalDate, region: String): String? {
        val today = date.toString() // ISO dates compare as text.
        return events.firstOrNull { event ->
            event.dates.any { (from, to) -> today in from..to } && (event.`in` == null || region in event.`in`) && region !in event.notIn
        }?.icon
    }

    companion object {
        fun parse(json: String): AppIconCalendar = Json.decodeFromString(serializer(), json)
    }
}
