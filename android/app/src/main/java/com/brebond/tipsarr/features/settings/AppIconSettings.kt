package com.brebond.tipsarr.features.settings

import android.content.Context
import android.content.res.Resources
import com.brebond.tipsarr.R
import com.brebond.tipsarr.core.support.AppIconCalendar
import java.time.LocalDate

/** The app icon's mode: automatic (follows `AppIconCalendar`, the default) or the icon the person picked, which never changes by itself. */
object AppIconSettings {
    private const val PREFS = "app_icon"
    private const val AUTOMATIC = "automatic"

    private fun prefs(context: Context) = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Without a saved mode, an icon picked before the automatic mode existed stays. */
    fun isAutomatic(context: Context): Boolean {
        val prefs = prefs(context)
        if (!prefs.contains(AUTOMATIC)) prefs.edit().putBoolean(AUTOMATIC, !AppIconChoice.wasPicked(context)).apply()
        return prefs.getBoolean(AUTOMATIC, true)
    }

    /** Returns the icon now in place. */
    fun setAutomatic(context: Context, on: Boolean): AppIconChoice {
        prefs(context).edit().putBoolean(AUTOMATIC, on).apply()
        if (on) refresh(context)
        return AppIconChoice.current(context)
    }

    fun pick(context: Context, choice: AppIconChoice) {
        prefs(context).edit().putBoolean(AUTOMATIC, false).apply()
        AppIconChoice.select(context, choice)
    }

    /** Follows the calendar if the person left it automatic. */
    @Synchronized
    fun refresh(context: Context) {
        if (!isAutomatic(context)) return
        val calendar = AppIconCalendar.parse(context.resources.openRawResource(R.raw.icon_calendar).bufferedReader().use { it.readText() })
        // The phone's own region: the app's resources may be set to a language picked in Settings, without one.
        val region = Resources.getSystem().configuration.locales[0].country.uppercase()
        val choice = AppIconChoice.ofTheme(calendar.icon(LocalDate.now(), region)) ?: return
        if (choice != AppIconChoice.current(context)) AppIconChoice.select(context, choice)
    }
}
