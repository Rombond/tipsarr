package com.brebond.tipsarr.core.auth

import kotlinx.serialization.Serializable
import java.net.URI

/** One signed-in user on one server. Stored encrypted (see [SecureStore]). */
@Serializable
data class Account(
    val serverUrl: String,
    val userId: String,
    val name: String,
    val token: String,
    val lastUsed: Long,
) {
    val id: String get() = makeId(serverUrl, userId)
    val host: String get() = runCatching { URI(serverUrl).host }.getOrNull()?.lowercase() ?: serverUrl

    /** `host` or `host:port`, how a push names a server: the app registers with it and the alert brings it back. */
    val serverKey: String get() = serverKey(serverUrl)

    companion object {
        fun serverKey(serverUrl: String): String {
            val uri = runCatching { URI(serverUrl) }.getOrNull() ?: return serverUrl.lowercase()
            return (uri.host ?: "").lowercase() + (if (uri.port > 0) ":${uri.port}" else "")
        }

        fun makeId(server: String, userId: String): String =
            "${runCatching { URI(server).host }.getOrNull() ?: server}|$userId"
    }
}
