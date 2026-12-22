package com.brebond.tipsarr.core.push

import com.brebond.tipsarr.core.api.ApiError
import com.brebond.tipsarr.core.push.RequestAlerts.Shown
import com.brebond.tipsarr.ui.RequestState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RequestAlertsTest {
    private val silent = mapOf("event" to "request.created", "id" to "r1", "server" to "tipsarr.example")

    @Test fun silentPushIsNotAnAlert() {
        assertEquals("r1", RequestAlerts.withdrawnId(silent, hasNotification = false))
        assertNull(RequestAlerts.withdrawnId(silent, hasNotification = true))
        assertNull(RequestAlerts.withdrawnId(silent + ("event" to "request.approved"), hasNotification = false))
        assertNull(RequestAlerts.withdrawnId(silent - "id", hasNotification = false))
        assertNull(RequestAlerts.withdrawnId(silent + ("title" to "New request"), hasNotification = false)) // data-only alert
    }

    @Test fun removesOnlyTheNewRequestAlertOfThatRequest() {
        assertTrue(RequestAlerts.matches(Shown("r1", 0, "admin"), "r1", "tipsarr.example"))
        assertFalse(RequestAlerts.matches(Shown("r2", 0, "admin"), "r1", "tipsarr.example"))
        assertFalse(RequestAlerts.matches(Shown("r1", 0, "requests"), "r1", "tipsarr.example")) // a newer "approved" replaced it
        assertFalse(RequestAlerts.matches(Shown("live:r1", 0, "live"), "r1", "tipsarr.example"))
        assertFalse(RequestAlerts.matches(Shown(null, 0, "admin"), "r1", null))
    }

    @Test fun alertOfAnotherServerStays() {
        assertFalse(RequestAlerts.matches(Shown("r1", 0, "admin", "other.example"), "r1", "tipsarr.example"))
        assertTrue(RequestAlerts.matches(Shown("r1", 0, "admin", "Tipsarr.example"), "r1", "tipsarr.example"))
        assertTrue(RequestAlerts.matches(Shown("r1", 0, "admin", "tipsarr.example"), "r1", null))
    }

    @Test fun onlyAClearAnswerRemovesAnAlert() {
        assertFalse(RequestAlerts.isHandled(RequestState.Requested, null, sure = true))
        for (state in RequestState.entries - RequestState.Requested) assertTrue(RequestAlerts.isHandled(state, null, sure = false))
        val gone = ApiError.Http(404, "not_found", null)
        assertTrue(RequestAlerts.isHandled(null, gone, sure = true))
        assertFalse(RequestAlerts.isHandled(null, gone, sure = false))
        assertFalse(RequestAlerts.isHandled(null, ApiError.Http(404, null, null), sure = true)) // a proxy's page
        assertFalse(RequestAlerts.isHandled(null, ApiError.Http(401, "unauthorized", null), sure = true))
        assertFalse(RequestAlerts.isHandled(null, ApiError.Unreachable, sure = true))
    }
}
