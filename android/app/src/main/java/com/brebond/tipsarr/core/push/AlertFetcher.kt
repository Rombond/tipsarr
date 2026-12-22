package com.brebond.tipsarr.core.push

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.brebond.tipsarr.BuildConfig
import com.brebond.tipsarr.core.api.ApiClient
import com.brebond.tipsarr.core.api.TipsarrApi
import com.brebond.tipsarr.core.auth.Account
import com.brebond.tipsarr.core.images.ImageSource
import com.brebond.tipsarr.core.images.TmdbSize
import kotlinx.serialization.KSerializer
import okhttp3.OkHttpClient
import okhttp3.Request
import java.util.concurrent.TimeUnit

/** What replaces the generic text. [title] null keeps the push's. */
class CompletedAlert(val title: String?, val body: String, val poster: Bitmap?)

/**
 * Reads what an alert is about from the server of the matching account. Blocking: called on FCM's worker thread, which
 * has about 20 s; hence its own client with a short limit per call and no retry.
 */
class AlertFetcher(private val accounts: List<Account>, private val text: AlertText) {
    /** Null when the alert must show as it came. Never throws. */
    fun complete(message: AlertMessage): CompletedAlert? = runCatching {
        // The host named by the push only picks an account: the address called is always the one stored with its token.
        accountsFor(accounts, message.server).firstNotNullOfOrNull { read(message, it) }
    }.getOrNull() // unreachable or too slow: another account of the same server would wait again

    /** Null when this account may not see the item (or the answer is not one); throws when the server does not answer. */
    private fun read(message: AlertMessage, account: Account): CompletedAlert? {
        val event = message.event
        val title = text.title(event)
        return if (event.startsWith("issue.")) {
            val issue = json(account, "/issues/${message.id}", AlertIssue.serializer()) ?: return null
            CompletedAlert(title, text.body(event, issue), poster(account, issue.posterPath))
        } else {
            val request = json(account, "/requests/${message.id}", AlertRequest.serializer()) ?: return null
            CompletedAlert(title, text.body(event, request), poster(account, request.posterPath))
        }
    }

    private fun <T> json(account: Account, path: String, serializer: KSerializer<T>): T? =
        get(account, account.serverUrl.trimEnd('/') + "/api/v1" + path)?.let { ApiClient.json.decodeFromString(serializer, String(it, Charsets.UTF_8)) }

    private fun poster(account: Account, path: String?): Bitmap? {
        if (path.isNullOrEmpty()) return null
        return runCatching {
            get(account, ImageSource(account.serverUrl, account.token).tmdbUrl(TmdbSize.W342, path))?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }
        }.getOrNull()
    }

    /** Null for any answer but a 2xx. OkHttp drops the token when a redirect leaves the server. */
    private fun get(account: Account, url: String): ByteArray? {
        val request = Request.Builder().url(url)
            .header("Authorization", "Bearer ${account.token}")
            .header("X-Tipsarr-Language", TipsarrApi.currentLanguage())
            .header("X-Tipsarr-App", "android/${BuildConfig.APP_VERSION}")
            .build()
        return http.newCall(request).execute().use { if (it.isSuccessful) it.body.bytes() else null }
    }

    companion object {
        /** Someone away from a home-only server waits this long for the generic alert. */
        private const val TIMEOUT_S = 5L
        private val http by lazy { OkHttpClient.Builder().callTimeout(TIMEOUT_S, TimeUnit.SECONDS).cache(null).build() }

        /**
         * The accounts of the server an alert names. Two people can share a phone and a server: the one who used it last
         * comes first, the others are tried when that one may not see the item.
         */
        fun accountsFor(accounts: List<Account>, server: String?): List<Account> =
            if (server == null) emptyList() else accounts.filter { it.serverKey == server }.sortedByDescending { it.lastUsed }
    }
}
