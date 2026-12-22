package com.brebond.tipsarr.core.push

import kotlinx.serialization.Serializable

/** The parts of `GET /requests/{id}` an alert shows. */
@Serializable
data class AlertRequest(
    val title: String,
    val posterPath: String? = null,
    val seasons: List<Int> = emptyList(),
    val requestedBy: AlertPerson? = null,
    val declineReason: String? = null,
)

/** The parts of `GET /issues/{id}` an alert shows. */
@Serializable
data class AlertIssue(
    val title: String,
    val posterPath: String? = null,
    val season: Int = 0,
    val episode: Int = 0,
    val createdBy: AlertPerson? = null,
    val resolvedBy: AlertPerson? = null,
    val comments: List<AlertComment> = emptyList(),
)

@Serializable
data class AlertPerson(val name: String = "")

@Serializable
data class AlertComment(val user: AlertPerson = AlertPerson(), val createdAt: Long = 0)

/** Words an alert. The iOS `AlertText` says the same. [lookup] finds a text by its resource name, null when unknown. */
class AlertText(private val lookup: (String) -> String?) {
    /** Null for an event this version does not know: the push's own title stays. */
    fun title(event: String): String? = lookup("push_" + event.replace('.', '_'))

    fun body(event: String, request: AlertRequest): String {
        val subject = subject(request.title, seasons(request.seasons))
        val who = request.requestedBy?.name.orEmpty()
        val reason = request.declineReason.orEmpty()
        return when {
            event == "request.created" && who.isNotEmpty() -> format("m_push_requested", who, subject)
            event == "request.declined" && reason.isNotEmpty() -> format("m_push_declined_reason", subject, reason)
            else -> subject
        }
    }

    fun body(event: String, issue: AlertIssue): String {
        val subject = subject(issue.title, place(issue.season, issue.episode))
        val (key, who) = when (event) {
            "issue.created" -> "m_push_issue_reported" to issue.createdBy?.name
            "issue.comment" -> "m_push_issue_commented" to issue.comments.maxByOrNull { it.createdAt }?.user?.name
            "issue.resolved" -> "m_push_issue_resolved" to issue.resolvedBy?.name
            else -> "" to null
        }
        return if (who.isNullOrEmpty()) subject else format(key, who, subject)
    }

    private fun subject(title: String, detail: String?): String =
        if (detail == null) title else format("m_push_with_detail", title, detail)

    private fun place(season: Int, episode: Int): String? = when {
        season <= 0 -> null
        episode <= 0 -> seasons(listOf(season))
        else -> format("issue_s_e", season.toString(), episode.toString())
    }

    /** "Season 2" / "Seasons 1, 2": the text holds both forms, separated by " | ". */
    private fun seasons(numbers: List<Int>): String? {
        if (numbers.isEmpty()) return null
        val forms = lookup("req_seasons").orEmpty().split(" | ")
        return String.format(if (numbers.size > 1) forms.last() else forms.first(), numbers.sorted().joinToString(", "))
    }

    private fun format(name: String, vararg args: String): String = String.format(lookup(name).orEmpty(), *args)
}
