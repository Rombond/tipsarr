package com.brebond.tipsarr.core.push

import android.app.NotificationManager
import android.content.Context
import com.brebond.tipsarr.core.api.ApiError
import com.brebond.tipsarr.core.api.TipsarrApi
import com.brebond.tipsarr.core.api.request
import com.brebond.tipsarr.core.auth.Account
import com.brebond.tipsarr.core.auth.AccountStore
import com.brebond.tipsarr.ui.RequestState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Removes the "New request" alerts of requests that were handled elsewhere (the iOS `RequestAlerts`): on the server's silent
 * push, and when the app is open, for the pushes that never arrived. Other alerts stay.
 */
object RequestAlerts {
    private const val EVENT = "request.created"
    /** The channel of new-request alerts, only them: `PushManager.channel(EVENT)`, the relay's category. */
    private const val CHANNEL = "admin"

    /** Extra naming the server on the alerts this app posts itself; those the system shows for FCM have none. */
    const val EXTRA_SERVER = "tipsarr.server"

    /** What identifies an alert on screen. Alerts are tagged with the request id, whatever they say about it. */
    data class Shown(val tag: String?, val id: Int, val channel: String?, val server: String? = null) {
        /** Only new-request alerts use this channel: a later "approved" or "available" one with the same tag is on another. */
        val isNewRequest: Boolean get() = tag != null && id == 0 && channel == CHANNEL
    }

    /**
     * The request id of a silent push: the event of the alert to remove, without anything to show. An alert the app builds
     * itself (#115) has no notification block either, but carries its fallback text in the data.
     */
    fun withdrawnId(data: Map<String, String>, hasNotification: Boolean): String? =
        if (!hasNotification && data["title"] == null && data["event"] == EVENT) data["id"]?.takeIf { it.isNotEmpty() } else null

    fun matches(shown: Shown, requestId: String, server: String?): Boolean =
        shown.isNewRequest && shown.tag == requestId && (shown.server.isNullOrEmpty() || server.isNullOrEmpty() || shown.server.equals(server, ignoreCase = true))

    /**
     * Whether the server's answer about the request says its alert is over. "Not found" means deleted only when the alert is
     * known to be from this server ([sure]): another account's server would say the same.
     */
    fun isHandled(state: RequestState?, error: ApiError?, sure: Boolean): Boolean = when {
        state != null -> state != RequestState.Requested
        error is ApiError.Http -> sure && error.status == 404 && error.code == "not_found"
        else -> false
    }

    /** True when the message was a silent push, handled here. Works with the app closed, without network. */
    fun onPush(context: Context, data: Map<String, String>, hasNotification: Boolean): Boolean {
        val id = withdrawnId(data, hasNotification) ?: return false
        remove(context, id, data["server"])
        return true
    }

    /** Asks the server about each new-request alert on screen; no alert, no call. For people who manage requests. */
    suspend fun cleanUp(context: Context, account: Account) {
        val server = PushManager.serverKey(account.serverUrl)
        val alerts = shown(context).filter { it.isNewRequest && (it.server.isNullOrEmpty() || it.server.equals(server, ignoreCase = true)) }
        if (alerts.isEmpty()) return
        val onlyAccount = withContext(Dispatchers.IO) { AccountStore(context).accounts.size == 1 }
        val api = TipsarrApi(account.serverUrl, account.token)
        for (alert in alerts) {
            val id = alert.tag ?: continue
            var state: RequestState? = null
            var error: ApiError? = null
            try { state = api.request(id).state } catch (e: ApiError) { error = e }
            if (error == ApiError.Unreachable) return
            if (isHandled(state, error, sure = !alert.server.isNullOrEmpty() || onlyAccount)) remove(context, id, server)
        }
    }

    private fun manager(context: Context) = context.getSystemService(NotificationManager::class.java)

    private fun shown(context: Context): List<Shown> = runCatching { manager(context).activeNotifications }.getOrNull().orEmpty().map {
        Shown(it.tag, it.id, it.notification.channelId, it.notification.extras?.getString(EXTRA_SERVER))
    }

    private fun remove(context: Context, requestId: String, server: String?) {
        if (shown(context).any { matches(it, requestId, server) }) manager(context).cancel(requestId, 0)
    }
}
