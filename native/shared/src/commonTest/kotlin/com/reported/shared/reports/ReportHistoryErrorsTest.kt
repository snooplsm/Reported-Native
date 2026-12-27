package com.reported.shared.reports

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse

class ReportHistoryErrorsTest {
    @Test fun serverExceptionsDoNotExposeRequestOrResponse() {
        val raw = "Server error(GET https://example.com/parse?username=private@example.com) invalid: 530 Unknown Status Code. Text: {secret:123}"
        val failure = ReportHistoryErrors.describe("load", raw)
        assertEquals("server", failure.reason)
        assertFalse(failure.message.contains("https://"))
        assertFalse(failure.message.contains("private@example.com"))
        assertFalse(failure.message.contains("secret"))
        assertEquals("The report service is temporarily unavailable. Please try again shortly.", failure.message)
        assertEquals("server", ReportHistoryErrors.describe("load", "Server error(GET https://example.com): 530 Unknown Status Code").reason)
    }

    @Test fun operationAndConnectivityMessagesAreSafe() {
        assertEquals("session", ReportHistoryErrors.describe("load", "HTTP 401 Unauthorized").reason)
        assertEquals("offline", ReportHistoryErrors.describe("load", "UnknownHostException: private.internal").reason)
        assertEquals("timeout", ReportHistoryErrors.describe("detail", "SocketTimeoutException").reason)
        assertEquals("Unable to delete this report. Please try again.", ReportHistoryErrors.describe("delete", "Unexpected stack trace").message)
        assertEquals("Only pending reports can be deleted.", ReportHistoryErrors.describe("delete", "Only pending reports can be deleted.").message)
    }
}
