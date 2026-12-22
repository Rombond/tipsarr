package com.brebond.tipsarr.core.api

import kotlinx.serialization.Serializable

/** What the server keeps for this install (never the token itself). */
data class PushRegistration(val categories: Int, val language: String)

@Serializable
private data class RegisterDeviceBody(
    val pushToken: String,
    val language: String,
    val server: String,
    val categories: Long? = null,
    /** This app completes its alerts (title, poster, names) from the server before showing them. */
    val enrich: Boolean? = null,
)

@Serializable
private data class PushDeviceBody(val categories: Long = 7, val language: String = "en")

/** `server` is the host (and port) this app reaches the server on; it comes back in every alert. `categories` null keeps what the server has. */
suspend fun TipsarrApi.registerDevice(token: String, language: String, server: String, categories: Int?): PushRegistration {
    val body = RegisterDeviceBody(token, language, server, categories?.toLong(), enrich = true)
    val device = try {
        putDevice(body)
    } catch (e: ApiError.Http) {
        // A server older than `enrich` refuses the unknown field: register without it, alerts stay generic.
        if (e.status != 422) throw e
        putDevice(body.copy(enrich = null))
    }
    return PushRegistration(device.categories.toInt(), device.language)
}

private suspend fun TipsarrApi.putDevice(body: RegisterDeviceBody): PushDeviceBody =
    put("/me/devices/current", body, RegisterDeviceBody.serializer(), PushDeviceBody.serializer())

suspend fun TipsarrApi.unregisterDevice() = delete("/me/devices/current")
