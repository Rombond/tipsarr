package com.brebond.tipsarr.features.collection

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.brebond.tipsarr.core.api.ApiError
import com.brebond.tipsarr.core.api.CollectionDetail
import com.brebond.tipsarr.core.api.CollectionRequestResult
import com.brebond.tipsarr.core.api.MediaType
import com.brebond.tipsarr.core.api.Profile
import com.brebond.tipsarr.core.api.Quota
import com.brebond.tipsarr.core.api.RequestOptions
import com.brebond.tipsarr.core.api.TipsarrApi
import com.brebond.tipsarr.core.api.collection
import com.brebond.tipsarr.core.api.myQuota
import com.brebond.tipsarr.core.api.requestCollection
import com.brebond.tipsarr.core.api.requestOptions

/** Navigation value for the collection screen: the saga's id and the name shown until the detail loads. */
data class CollectionRoute(val id: Int, val name: String)

/** The collection screen's state: the saga, what the request sheet needs, and the in-flight request. */
class CollectionModel(val route: CollectionRoute, private val api: TipsarrApi, private val me: () -> Profile) {
    var collection by mutableStateOf<CollectionDetail?>(null)
        private set
    /** Set only when nothing is shown yet; a failed reload keeps what is on screen. */
    var error by mutableStateOf<ApiError?>(null)
        private set

    /** Quality profiles and folders for the request sheet; null when the server has nothing to choose. */
    var options by mutableStateOf<RequestOptions?>(null)
        private set
    /** The person's request limits, read when the sheet opens; null when unknown. */
    var quota by mutableStateOf<Quota?>(null)
        private set
    var busy by mutableStateOf(false)
        private set

    /** May this person request movies? Drives the "request the missing" button. */
    val mayRequest: Boolean get() = me().mayRequest(MediaType.Movie)

    suspend fun load() {
        try {
            collection = api.collection(route.id)
            error = null
        } catch (e: ApiError) {
            // A reload behind an open sheet or a shown collection must not replace what is on screen.
            if (collection == null) error = e
        }
    }

    /** Reads what the request sheet needs: options are optional, the quota is best effort. */
    suspend fun prepareRequest() {
        options = api.requestOptions(MediaType.Movie)
        refreshQuota()
    }

    /** Best effort: a failed read leaves the previous quota in place. */
    suspend fun refreshQuota() {
        quota = runCatching { api.myQuota() }.getOrNull() ?: quota
    }

    suspend fun submitRequest(tmdbIds: List<Int>, profileId: Int?, folder: String?): CollectionRequestResult {
        busy = true
        try {
            val result = api.requestCollection(route.id, tmdbIds, profileId, folder)
            // First request ever: the right moment to ask for the notification permission, once.
            if (result.requested.isNotEmpty()) com.brebond.tipsarr.core.push.PushManager.askAfterFirstRequestLater()
            return result
        } finally {
            busy = false
        }
    }
}