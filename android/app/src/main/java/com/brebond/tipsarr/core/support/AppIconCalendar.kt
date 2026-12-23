package com.brebond.tipsarr.core.support

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.time.LocalDate

/**
 * The icon of the day for the automatic app icon: a holiday of the phone's region, else the season.
 * `res/raw/icon_calendar.json` is built by `design/icon/build-calendar.mjs`; the iOS app reads the same file with the same rules.
 */
@Serializable
data class AppIconCalendar(
    /** By priority: the first one that matches wins. */
    val events: List<Event>,
    /** First day (`MM-dd`) and icon of each season in the northern hemisphere, in the year's order. */
    val seasons: List<List<String>>,
    val southern: List<String>,
) {
    /** `in`: regions that show it, null for all of them except `notIn`. `dates`: first and last day, both included. */
    @Serializable
    data class Event(val icon: String, val `in`: List<String>? = null, val notIn: List<String> = emptyList(), val dates: List<List<String>>)

    /** The theme id of the day (as in `design/icon/themes`). */
    fun icon(date: LocalDate, region: String): String {
        val today = date.toString() // ISO dates compare as text.
        events.firstOrNull { event ->
            event.dates.any { (from, to) -> today in from..to } && (event.`in` == null || region in event.`in`) && region !in event.notIn
        }?.let { return it.icon }
        // Before the first one of the year it is still the last one, winter.
        val index = seasons.indexOfLast { it[0] <= today.substring(5) }.let { if (it < 0) seasons.lastIndex else it }
        return seasons[(index + if (region in southern) 2 else 0) % seasons.size][1]
    }

    companion object {
        fun parse(json: String): AppIconCalendar = Json.decodeFromString(serializer(), json)
    }
}
