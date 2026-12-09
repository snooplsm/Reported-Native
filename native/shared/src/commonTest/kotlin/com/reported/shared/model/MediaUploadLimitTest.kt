package com.reported.shared.model

import kotlin.test.Test
import kotlin.test.assertEquals

class MediaUploadLimitTest {
    @Test fun defaultAndValidRemoteLimits() {
        try {
            RemoteConfigOverrides.applyMediaUploadLimit(null)
            assertEquals(20_000_000L, RemoteConfigOverrides.mediaUploadMaxBytes)
            RemoteConfigOverrides.applyMediaUploadLimit("35")
            assertEquals(35_000_000L, RemoteConfigOverrides.mediaUploadMaxBytes)
        } finally { RemoteConfigOverrides.applyMediaUploadLimit(null) }
    }

    @Test fun invalidValuesCannotDisableLimit() {
        try {
            for (value in listOf("", "0", "-1", "101", "99999999999999999999999", "twenty", "20.5")) {
                RemoteConfigOverrides.applyMediaUploadLimit(value)
                assertEquals(20_000_000L, RemoteConfigOverrides.mediaUploadMaxBytes, value)
            }
        } finally { RemoteConfigOverrides.applyMediaUploadLimit(null) }
    }
}
