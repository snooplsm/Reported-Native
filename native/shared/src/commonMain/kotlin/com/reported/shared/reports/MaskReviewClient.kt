package com.reported.shared.reports

import com.reported.shared.session.SessionStore
import com.reported.shared.session.platformSettings
import com.reported.shared.model.SubmitReportMediaFile
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.Json
import io.ktor.client.HttpClient
import io.ktor.client.call.body
import io.ktor.client.request.get
import io.ktor.client.request.post
import io.ktor.client.request.header
import io.ktor.client.request.parameter
import io.ktor.client.request.setBody
import io.ktor.http.ContentType
import io.ktor.http.contentType
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonPrimitive

@Serializable
data class MaskReviewCandidate(
    val id: String, val label: String, val prompt: String, val confidence: Double,
    @SerialName("mask_url") val maskUrl: String
)

@Serializable
data class MaskReviewPhoto(
    val id: String,
    @SerialName("report_id") val reportId: String,
    @SerialName("photo_index") val photoIndex: Int,
    val scores: Map<String, Double>,
    val state: String,
    val width: Int = 0, val height: Int = 0,
    @SerialName("image_url") val imageUrl: String,
    val masks: List<MaskReviewCandidate> = emptyList()
)

@Serializable
data class MaskReviewFeed(
    val items: List<MaskReviewPhoto>,
    @SerialName("next_cursor") val nextCursor: Long? = null
)

@Serializable
private data class MaskSelection(val complaint: String, @SerialName("mask_ids") val maskIds: List<String>)

@Serializable
data class ReviewObservation(
    @SerialName("photo_index") val photoIndex: Int,
    @SerialName("model_version") val modelVersion: String,
    val scores: Map<String,Double>
)

internal fun reviewObservations(files: List<SubmitReportMediaFile>): List<ReviewObservation> =
    files.filterNot { it.isVideo }.mapIndexedNotNull { index, file ->
        val bike=file.blockedBikeLaneConfidence
        val crossing=file.blockedCrosswalkConfidence
        if (!bike.isFinite() || !crossing.isFinite() || maxOf(bike,crossing)<.65) null
        else ReviewObservation(index,file.modelVersion,mapOf("blocked_bike_lane" to bike.coerceIn(0.0,1.0),"blocked_crosswalk" to crossing.coerceIn(0.0,1.0)))
    }

@Serializable
private data class ReviewRegistration(val observations: List<ReviewObservation>)
@Serializable
private data class PendingReview(val reportId: String,val userId: String,val observations: List<ReviewObservation>)

class MaskReviewClient(private val client: HttpClient, private val sessionStore: SessionStore) {
    private val origin = "https://sam3.rprtd.app"
    private val settings=platformSettings()
    private val json=Json { ignoreUnknownKeys=true }
    private val scope=CoroutineScope(SupervisorJob()+Dispatchers.Default)
    private val mutex=Mutex()
    private val flushMutex=Mutex()
    private val queueKey="reported.mask-review.outbox"
    init { scope.launch { while(isActive) { flush(); delay(60_000) } } }

    internal suspend fun enqueue(reportId: String,files: List<SubmitReportMediaFile>,userId: String) {
        val observations=reviewObservations(files)
        if(observations.isEmpty() || userId.isBlank()) return
        // Persist first. Neither connectivity nor SAM availability can turn a
        // successfully submitted complaint into a failed submission.
        runCatching { mutex.withLock {
            val pending=pending().filterNot { it.reportId==reportId }+PendingReview(reportId,userId,observations)
            settings.putString(queueKey,json.encodeToString(kotlinx.serialization.builtins.ListSerializer(PendingReview.serializer()),pending))
        } }
        scope.launch { flush() }
    }

    private fun pending(): List<PendingReview> = runCatching {
        json.decodeFromString(kotlinx.serialization.builtins.ListSerializer(PendingReview.serializer()),settings.getString(queueKey,"[]"))
    }.getOrDefault(emptyList())

    private suspend fun flush() {
        try { flushMutex.withLock {
            val session=sessionStore.read()?.takeIf { it.isAuthorized } ?: return@withLock
            val snapshot=mutex.withLock { pending() }
            for(item in snapshot.filter { it.userId==session.objectId }) {
                try {
                    withTimeout(10_000) { client.post("$origin/v1/review/reports/${item.reportId}") {
                        header("X-Parse-Session-Token",session.sessionToken)
                        contentType(ContentType.Application.Json)
                        setBody(ReviewRegistration(item.observations))
                    } }
                    mutex.withLock {
                        val remaining=pending().filterNot { it.reportId==item.reportId && it.userId==item.userId }
                        settings.putString(queueKey,json.encodeToString(kotlinx.serialization.builtins.ListSerializer(PendingReview.serializer()),remaining))
                    }
                } catch(error: Exception) {
                    if(error is CancellationException && error !is TimeoutCancellationException) throw error
                    break
                }
            }
        } } catch(error: Exception) {
            if(error is CancellationException) throw error
        }
    }
    private suspend fun token(): String = sessionStore.read()?.takeIf { it.isAuthorized }?.sessionToken
        ?: error("Sign in to review photos.")

    suspend fun feed(cursor: String): MaskReviewFeed {
        val token = token()
        return client.get("$origin/v1/review/feed") {
            header("X-Parse-Session-Token", token)
            if (cursor.isNotEmpty()) parameter("before", cursor)
        }.body()
    }

    suspend fun photo(id: String): MaskReviewPhoto {
        require(id.matches(Regex("^[a-fA-F0-9-]{36}$")))
        val token = token()
        return client.get("$origin/v1/review/items/$id") { header("X-Parse-Session-Token", token) }.body()
    }

    suspend fun asset(path: String): ByteArray {
        require(path.startsWith("/v1/review/items/") && !path.contains("..") && !path.contains('?'))
        val token = token()
        return client.get(origin + path) { header("X-Parse-Session-Token", token) }.body()
    }

    suspend fun save(id: String, complaint: String, maskIds: List<String>): String {
        require(id.matches(Regex("^[a-fA-F0-9-]{36}$")))
        val token = token()
        val response = client.post("$origin/v1/review/items/$id/reviews") {
            header("X-Parse-Session-Token", token)
            contentType(ContentType.Application.Json)
            setBody(MaskSelection(complaint, maskIds))
        }.body<JsonObject>()
        return response.getValue("id").jsonPrimitive.content
    }
}
