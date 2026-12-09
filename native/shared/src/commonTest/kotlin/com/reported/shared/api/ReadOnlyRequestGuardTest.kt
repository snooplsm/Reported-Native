package com.reported.shared.api

import com.reported.shared.model.RemoteConfigOverrides
import io.ktor.http.HttpMethod
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.client.request.get
import io.ktor.client.request.post
import io.ktor.client.request.put
import io.ktor.client.request.patch
import io.ktor.client.request.delete
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.test.assertEquals

class ReadOnlyRequestGuardTest {
    private fun configure(value: String?) {
        RemoteConfigOverrides.apply(null, null, null, null, null, readOnly = value)
    }

    @AfterTest
    fun reset() = configure(null)

    @Test
    fun writesAreEnabledByDefault() {
        configure(null)
        assertFalse(RemoteConfigOverrides.readOnly)
        listOf(HttpMethod.Post, HttpMethod.Put, HttpMethod.Patch, HttpMethod.Delete).forEach(::requireRequestAllowed)
    }

    @Test
    fun readOnlyBlocksAllMutationMethodsButAllowsBrowsing() {
        configure("true")
        assertTrue(RemoteConfigOverrides.readOnly)
        listOf(HttpMethod.Get, HttpMethod.Head, HttpMethod.Options).forEach(::requireRequestAllowed)
        listOf(HttpMethod.Post, HttpMethod.Put, HttpMethod.Patch, HttpMethod.Delete).forEach { method ->
            val error = assertFailsWith<IllegalStateException> { requireRequestAllowed(method) }
            assertTrue(error.message.orEmpty().contains("read-only"))
        }
    }

    @Test
    fun policyIsCheckedForEveryRequestAndCanBeReenabled() {
        configure("false")
        requireRequestAllowed(HttpMethod.Post)
        configure("true")
        assertFailsWith<IllegalStateException> { requireRequestAllowed(HttpMethod.Post) }
        assertFailsWith<IllegalStateException> { RemoteConfigOverrides.requireWritable() }
        configure("false")
        requireRequestAllowed(HttpMethod.Post)
        RemoteConfigOverrides.requireWritable()
    }

    @Test
    fun blockedRequestsNeverReachTheNetworkAndReadsStillWork() = runTest {
        var requestsSent = 0
        val client = HttpClient(MockEngine {
            requestsSent++
            respond("ok")
        }) { install(ReadOnlyRequestGuard) }
        try {
            configure("true")
            client.get("https://example.test/reports")
            assertEquals(1, requestsSent)
            assertFailsWith<IllegalStateException> { client.post("https://example.test/files/photo.jpg") }
            assertFailsWith<IllegalStateException> { client.post("https://example.test/classes/submission") }
            assertFailsWith<IllegalStateException> { client.put("https://example.test/users/123") }
            assertFailsWith<IllegalStateException> { client.patch("https://example.test/reports/123") }
            assertFailsWith<IllegalStateException> { client.delete("https://example.test/reports/123") }
            assertEquals(1, requestsSent)
            configure("false")
            client.post("https://example.test/classes/submission")
            assertEquals(2, requestsSent)
        } finally {
            client.close()
        }
    }
}
