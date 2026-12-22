package com.brebond.tipsarr.core.push

import com.brebond.tipsarr.core.api.ApiClient
import com.brebond.tipsarr.core.auth.Account
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AlertTest {
    private val data = mapOf(
        "event" to "request.available", "id" to "r1", "server" to "Tipsarr.example:8080",
        "title" to "Now available", "body" to "Your request is ready to watch.", "channel" to "requests", "tag" to "r1",
    )

    // AlertMessage

    @Test fun parsesAlert() = assertEquals(
        AlertMessage("request.available", "r1", "tipsarr.example:8080", "Now available", "Your request is ready to watch.", "requests", "r1"),
        AlertMessage.parse(data),
    )

    @Test fun ignoresOtherMessages() {
        assertNull(AlertMessage.parse(data - "title")) // another data-only message
        assertNull(AlertMessage.parse(data + ("event" to "live")))
        assertNull(AlertMessage.parse(data - "id"))
        assertNull(AlertMessage.parse(data + ("id" to "../../me")))
    }

    @Test fun fallsBackOnTagAndChannel() {
        val alert = AlertMessage.parse(data - "tag" + ("channel" to "unknown"))!!
        assertEquals("r1", alert.tag)
        assertNull(alert.channel)
    }

    // Account of an alert

    private fun account(url: String, user: String, lastUsed: Long) = Account(url, user, user, "token-$user", lastUsed)

    @Test fun picksTheAccountsOfTheServer() {
        val home = account("https://home.example", "alice", 1)
        val port = account("https://home.example:8443/", "bob", 2)
        val other = account("https://other.example", "carol", 3)
        val recent = account("https://HOME.example", "dave", 4)
        val all = listOf(home, port, other, recent)
        assertEquals(listOf(recent, home), AlertFetcher.accountsFor(all, "home.example"))
        assertEquals(listOf(port), AlertFetcher.accountsFor(all, "home.example:8443"))
        assertTrue(AlertFetcher.accountsFor(all, "evil.example").isEmpty())
        assertTrue(AlertFetcher.accountsFor(all, null).isEmpty())
    }

    // Texts

    private val strings = mapOf(
        "push_request_created" to "New request",
        "m_push_requested" to "%1\$s requested %2\$s",
        "m_push_with_detail" to "%1\$s (%2\$s)",
        "m_push_declined_reason" to "%1\$s. Reason: %2\$s",
        "m_push_issue_reported" to "%1\$s reported an issue with %2\$s",
        "m_push_issue_commented" to "%1\$s commented on the issue with %2\$s",
        "m_push_issue_resolved" to "%1\$s resolved the issue with %2\$s",
        "req_seasons" to "Season %1\$s | Seasons %1\$s",
        "issue_s_e" to "S%1\$s · E%2\$s",
    )
    private val text = AlertText(strings::get)

    private fun request(json: String) = ApiClient.json.decodeFromString(AlertRequest.serializer(), json)
    private fun issue(json: String) = ApiClient.json.decodeFromString(AlertIssue.serializer(), json)

    @Test fun titles() {
        assertEquals("New request", text.title("request.created"))
        assertNull(text.title("request.unknown"))
    }

    @Test fun wordsRequests() {
        val movie = request("""{"id":"r1","title":"Dune","posterPath":"/a.jpg","requestedBy":{"id":"u","name":"Alice 100%"},"declineReason":"Too long","stage":"declined"}""")
        assertEquals("Alice 100% requested Dune", text.body("request.created", movie))
        assertEquals("Dune", text.body("request.available", movie))
        assertEquals("Dune. Reason: Too long", text.body("request.declined", movie))
        assertEquals("Dune", text.body("request.declined", movie.copy(declineReason = null)))
        val show = request("""{"title":"Severance","seasons":[2,1],"requestedBy":{"name":"Alice"}}""")
        assertEquals("Alice requested Severance (Seasons 1, 2)", text.body("request.created", show))
        assertEquals("Severance (Season 2)", text.body("request.available", show.copy(seasons = listOf(2))))
    }

    @Test fun wordsIssues() {
        val thread = issue(
            """{"title":"Severance","season":1,"episode":3,"createdBy":{"name":"Alice"},"resolvedBy":{"name":"Carol"},
            "comments":[{"user":{"name":"Bob"},"createdAt":20},{"user":{"name":"Alice"},"createdAt":10}]}""",
        )
        assertEquals("Alice reported an issue with Severance (S1 · E3)", text.body("issue.created", thread))
        assertEquals("Bob commented on the issue with Severance (S1 · E3)", text.body("issue.comment", thread))
        assertEquals("Carol resolved the issue with Severance (S1 · E3)", text.body("issue.resolved", thread))
        assertEquals("Severance (Season 1)", text.body("issue.resolved", thread.copy(episode = 0, resolvedBy = null)))
        assertEquals("Dune", text.body("issue.comment", issue("""{"title":"Dune"}""")))
    }
}
