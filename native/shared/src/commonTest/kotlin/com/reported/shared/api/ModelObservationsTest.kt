package com.reported.shared.api

import com.reported.shared.model.SubmitReportCommand
import com.reported.shared.model.SubmitReportMediaFile
import com.reported.shared.model.UserSession
import com.reported.shared.reports.reviewObservations
import kotlinx.serialization.json.*
import kotlin.test.*

class ModelObservationsTest {
    @Test fun photoIndicesIgnoreVideosAndThresholdIsInclusive() {
        val command = SubmitReportCommand(plate="ABC123",plateRegion="NY",description="",notes="",
            address="NY",complaintIds=listOf("blocked_crosswalk"),mediaFiles=listOf(
                SubmitReportMediaFile("https://example.com/video.mp4",isVideo=true),
                SubmitReportMediaFile("https://example.com/low.jpg",blockedCrosswalkConfidence=.649),
                SubmitReportMediaFile("https://example.com/high.jpg",blockedBikeLaneConfidence=.65,
                    blockedCrosswalkConfidence=.72,modelVersion="test-model")))
        val body=buildParseSubmissionBody(command,UserSession(),"test",1)
        assertFalse(body.containsKey("model_observations"))
        val observations=Json.encodeToJsonElement(kotlinx.serialization.builtins.ListSerializer(com.reported.shared.reports.ReviewObservation.serializer()),reviewObservations(command.mediaFiles)).jsonArray
        assertEquals(1,observations.size)
        val item=observations[0].jsonObject
        assertEquals(1,item.getValue("photo_index").jsonPrimitive.int)
        assertEquals("test-model",item.getValue("model_version").jsonPrimitive.content)
        assertEquals(.65,item.getValue("scores").jsonObject.getValue("blocked_bike_lane").jsonPrimitive.double)
        assertEquals(.72,item.getValue("scores").jsonObject.getValue("blocked_crosswalk").jsonPrimitive.double)
        assertEquals("https://example.com/high.jpg",body.getValue("photoData1").jsonObject.getValue("url").jsonPrimitive.content)
    }
}
