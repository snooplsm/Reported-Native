package com.reported.shared.api

import com.reported.shared.model.RemoteConfigOverrides
import io.ktor.client.plugins.api.createClientPlugin
import io.ktor.http.HttpMethod

// Check every outgoing request, including background work and subsequent uploads.
internal val ReadOnlyRequestGuard = createClientPlugin("ReadOnlyRequestGuard") {
    onRequest { request, _ ->
        requireRequestAllowed(request.method)
    }
}

internal fun requireRequestAllowed(method: HttpMethod) {
    if (method !in listOf(HttpMethod.Get, HttpMethod.Head, HttpMethod.Options)) {
        RemoteConfigOverrides.requireWritable()
    }
}
