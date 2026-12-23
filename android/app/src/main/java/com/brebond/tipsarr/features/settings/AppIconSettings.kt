package com.brebond.tipsarr.features.settings

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.res.Resources
import com.brebond.tipsarr.R
import com.brebond.tipsarr.core.support.AppIconCalendar
import java.time.LocalDate
import kotlin.concurrent.thread

/** The app icon's mode: automatic (follows `AppIconCalendar`, the default) or the icon the person picked, which never changes by itself. */
object AppIconSettings {
    private const val PREFS = "app_icon"
    private const val AUTOMATIC = "automatic"
    /** Prefix of the icon given to an event, followed by its id. */
    private const val EVENT = "event_"
    /** Saved for an event that keeps the standard icon. */
    private const val USUAL = "usual"
    private const val JOB = 4201
    private const val JOB_PERIOD_MS = 3 * 60 * 60 * 1000L

    /** While the app is on screen its icon waits for the person to leave. */
    @Volatile var appVisible = false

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

    /** Most themed icons last one day: a light periodic job brings them, and the standard one back, without opening the app. */
    fun schedule(context: Context) {
        val jobs = context.getSystemService(JobScheduler::class.java) ?: return
        if (jobs.getPendingJob(JOB) != null) return
        jobs.schedule(JobInfo.Builder(JOB, ComponentName(context, AppIconJob::class.java)).setPeriodic(JOB_PERIOD_MS).build())
    }

    @Volatile private var loaded: AppIconCalendar? = null

    fun calendar(context: Context): AppIconCalendar = loaded
        ?: AppIconCalendar.parse(context.resources.openRawResource(R.raw.icon_calendar).bufferedReader().use { it.readText() }).also { loaded = it }

    /** The phone's own region: the app's resources may be set to a language picked in Settings, without one. */
    val region: String get() = Resources.getSystem().configuration.locales[0].country.uppercase()

    /** The icon an event shows in automatic mode, null for the standard one. */
    fun iconFor(context: Context, event: AppIconCalendar.Event): AppIconChoice? {
        val saved = prefs(context).getString(EVENT + event.id, null)
        if (saved == USUAL) return null
        return AppIconChoice.entries.firstOrNull { it.name == saved } ?: AppIconChoice.ofTheme(event.icons.first())
    }

    /** Gives an event its icon (null: the standard one). The mode does not change; the icon does, if the event is on, once the app is left. */
    fun setIconFor(context: Context, event: AppIconCalendar.Event, choice: AppIconChoice?) {
        prefs(context).edit().putString(EVENT + event.id, choice?.name ?: USUAL).apply()
    }

    /** Follows the calendar if the person left it automatic. */
    @Synchronized
    fun refresh(context: Context) {
        if (!isAutomatic(context)) return
        val choice = calendar(context).event(LocalDate.now(), region)?.let { iconFor(context, it) } ?: AppIconChoice.Light
        if (choice != AppIconChoice.current(context)) AppIconChoice.select(context, choice)
    }
}

class AppIconJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        if (AppIconSettings.appVisible) return false
        thread(name = "app-icon") {
            runCatching { AppIconSettings.refresh(applicationContext) }
            jobFinished(params, false)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = false
}
