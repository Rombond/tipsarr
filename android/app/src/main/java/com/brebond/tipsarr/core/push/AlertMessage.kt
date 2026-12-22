package com.brebond.tipsarr.core.push

/**
 * An alert the app completes itself (data-only, every value a string). It only carries an event, an id and the server's
 * host name; [title] and [body] are the relay's generic text, shown when the server does not answer.
 */
data class AlertMessage(
    val event: String,
    val id: String,
    val server: String?,
    val title: String,
    val body: String,
    val channel: String?,
    val tag: String,
) {
    companion object {
        private val ID = Regex("[A-Za-z0-9_-]{1,64}")

        /** Null when the message is not such an alert: other data-only messages carry no title. */
        fun parse(data: Map<String, String>): AlertMessage? {
            val event = data["event"]?.takeIf { it.startsWith("request.") || it.startsWith("issue.") } ?: return null
            val id = data["id"]?.takeIf(ID::matches) ?: return null
            val title = data["title"]?.takeIf { it.isNotBlank() } ?: return null
            return AlertMessage(
                event = event,
                id = id,
                server = data["server"]?.lowercase()?.takeIf { it.isNotBlank() },
                title = title,
                body = data["body"].orEmpty(),
                channel = data["channel"]?.takeIf { it in CHANNELS },
                tag = data["tag"]?.takeIf { it.isNotBlank() } ?: id,
            )
        }

        /** The channels of `PushManager.createChannels`: an alert on any other would not show at all. */
        private val CHANNELS = setOf("requests", "admin", "issues")
    }
}
