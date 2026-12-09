package com.reported.shared.api

import kotlinx.serialization.json.Json
import kotlin.test.*

class ReportStatusTest {
    private fun report(status: String) = Json.decodeFromString<ReportDto>("""{"status":$status}""").toModel(emptyMap())

    @Test fun pendingRepresentationsAllowDeletion() {
        for (value in listOf("0", "\"0\"", "\"PENDING\"", "\"Pending\"", "\" pending \"", """{"sId":0}""", """{"id":"0"}""", """{"key":"PENDING"}""", """{"name":"Pending"}""", """{"text":"Pending"}""")) {
            assertEquals(0, report(value).statusCode, value)
            assertTrue(report(value).canDelete, value)
        }
    }

    @Test fun submittedProcessingAndUnknownDoNotAllowDeletion() {
        for (value in listOf("1", "\"SUBMITTED\"", "-1", "\"Error Pending\"", "\"Processing\"", "null", "\"\"", "\"unknown\"", """{"sId":1,"name":"Pending"}""")) {
            assertFalse(report(value).canDelete, value)
        }
    }

    @Test fun numericPendingIsNotDisplayedAsSubmitted() {
        assertEquals("Pending", report("0").status)
        assertEquals("Submitted", report("1").status)
    }
}
