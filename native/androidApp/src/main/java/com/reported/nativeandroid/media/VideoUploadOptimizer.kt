@file:androidx.annotation.OptIn(markerClass = [androidx.media3.common.util.UnstableApi::class])

package com.reported.nativeandroid.media

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.container.Mp4LocationData
import androidx.media3.container.Mp4TimestampData
import androidx.media3.container.MdtaMetadataEntry
import androidx.media3.effect.Presentation
import androidx.media3.transformer.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import java.io.File
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.abs

internal object VideoUploadOptimizer {
    private data class Capture(val duration: Long, val location: String?, val date: String?, val width: Int, val height: Int)

    suspend fun compress(context: Context, source: Uri, limit: Long, onPhase: suspend (String) -> Unit = {}): File {
        val inputBytes = CompressionStorage.inputBytes(context, source)
        CompressionStorage.requireSpace(context, inputBytes)
        val capture = VideoCaptureMetadata.read(context, source)
        val metadata = MediaMetadataRetriever().use { reader ->
            reader.setDataSource(context, source)
            Capture(reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0,
                capture.location ?: reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_LOCATION),
                capture.date ?: reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DATE),
                reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 1280,
                reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 720)
        }
        check(metadata.duration > 0) { "Cannot read video duration. Your original has been kept." }
        val seconds = metadata.duration / 1000.0
        val longSide = maxOf(metadata.width, metadata.height)
        val steps = when {
            longSide > 2560 -> listOf(2560, 1920)
            longSide > 1920 -> listOf(1920)
            else -> emptyList()
        }
        suspend fun encode(bitrate: Int, height: Int): File {
            CompressionStorage.requireSpace(context, inputBytes)
            val output = File.createTempFile("reported-video-", ".mp4", context.cacheDir)
            try {
                withTimeout(300_000) { transcode(context, source, output, bitrate, metadata.location, metadata.date, height) }
                val duration = MediaMetadataRetriever().use { reader ->
                    reader.setDataSource(output.absolutePath)
                    reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
                }
                check(abs(duration - metadata.duration) < 200) { "Compression did not preserve the full video. Your original has been kept." }
                return output
            } catch (error: Throwable) { output.delete(); throw error }
        }
        for (side in steps) {
            val height = (metadata.height.toDouble() * side / longSide).toInt().let { it - it % 2 }
            val width = (metadata.width.toDouble() * side / longSide).toInt().let { it - it % 2 }
            onPhase("Compressing video: ${if (side == 2560) "4K → 1440p" else "→ 1080p"}")
            val output = encode((width.toLong() * height * 30 * .14).toInt().coerceAtLeast(150_000), height)
            if (output.length() in 1..limit) return output
            output.delete()
        }
        val targetHeight = (metadata.height.toDouble() * minOf(longSide, 1920) / longSide).toInt().let { it - it % 2 }
        onPhase("Compressing video: reducing bitrate at ${if (longSide >= 1920) "1080p" else "original resolution"}")
        // Budget audio/container overhead before searching the video bitrate.
        var low = 150_000
        var high = ((limit * 8 / seconds) * .90 - 128_000).toInt().coerceAtMost(20_000_000)
        check(high >= low) { "Video is too long for the upload limit. Please choose a shorter clip." }
        var best: File? = null
        try {
            // Four bounded encodes; every attempt reads the original, not a prior encode.
            repeat(4) {
                if (low > high) return@repeat
                if (best != null && CompressionStorage.availableBytes(context) < inputBytes) return@repeat
                CompressionStorage.requireSpace(context, inputBytes)
                val bitrate = low + (high - low) / 2
                val output = File.createTempFile("reported-video-", ".mp4", context.cacheDir)
                try {
                    withTimeout(300_000) { transcode(context, source, output, bitrate, metadata.location, metadata.date, targetHeight) }
                    val outputDuration = MediaMetadataRetriever().use { reader ->
                        reader.setDataSource(output.absolutePath)
                        reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
                    }
                    check(abs(outputDuration - metadata.duration) < 200) { "Compression did not preserve the full video. Your original has been kept." }
                    if (output.length() in 1..limit) {
                        best?.delete()
                        best = output
                        low = bitrate + 1
                    } else high = bitrate - 1
                } finally { if (best != output) output.delete() }
            }
            return best ?: error("Video cannot fit the upload limit without trimming. Please choose a shorter clip. Your original has been kept.")
        } catch (error: Throwable) { best?.delete(); throw error }
    }

    private suspend fun transcode(context: Context, source: Uri, output: File, bitrate: Int, location: String?, date: String?, sourceHeight: Int) =
        withContext(Dispatchers.Main) {
            suspendCancellableCoroutine<Unit> { continuation ->
                var transformer: Transformer? = null
                try {
                    val muxer = InAppMp4Muxer.Factory { entries ->
                        // Preserve extractor-provided metadata, including any other supported fields.
                        location?.let { raw ->
                            val match = Regex("([+-]\\d+(?:\\.\\d+)?)([+-]\\d+(?:\\.\\d+)?).*").matchEntire(raw)
                                ?: error("Cannot preserve video GPS metadata.")
                            entries.removeAll { it is Mp4LocationData }
                            entries.add(Mp4LocationData(match.groupValues[1].toFloat(), match.groupValues[2].toFloat()))
                            entries.add(MdtaMetadataEntry("com.apple.quicktime.location.ISO6709", raw.toByteArray(Charsets.UTF_8), 0, 1))
                        }
                        date?.let { raw ->
                            val parsed = listOf("yyyyMMdd'T'HHmmss.SSS'Z'", "yyyyMMdd'T'HHmmss'Z'", "yyyy-MM-dd'T'HH:mm:ss.SSSXXX", "yyyy-MM-dd'T'HH:mm:ssXXX")
                                .firstNotNullOfOrNull { pattern -> runCatching {
                                    SimpleDateFormat(pattern, Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC"); isLenient = false }.parse(raw)
                                }.getOrNull() } ?: error("Cannot preserve video capture date metadata.")
                            val timestamp = Mp4TimestampData.unixTimeToMp4TimeSeconds(parsed.time)
                            entries.removeAll { it is Mp4TimestampData }
                            entries.add(Mp4TimestampData(timestamp, timestamp))
                            entries.add(MdtaMetadataEntry("com.apple.quicktime.creationdate", raw.toByteArray(Charsets.UTF_8), 0, 1))
                        }
                    }
                    val encoder = DefaultEncoderFactory.Builder(context)
                        .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(bitrate).build()).build()
                    transformer = Transformer.Builder(context)
                        .setVideoMimeType(MimeTypes.VIDEO_H264)
                        .setAudioMimeType(MimeTypes.AUDIO_AAC)
                        .setMuxerFactory(muxer)
                        .setEncoderFactory(object : Codec.EncoderFactory by encoder {
                            override fun videoNeedsEncoding() = true
                        })
                        .addListener(object : Transformer.Listener {
                            override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                                if (continuation.isActive) continuation.resume(Unit)
                            }
                            override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                                if (continuation.isActive) continuation.resumeWithException(exportException)
                            }
                        }).build()
                    val item = EditedMediaItem.Builder(MediaItem.fromUri(source))
                        .setEffects(Effects(emptyList(), listOf(Presentation.createForHeight(sourceHeight))))
                        .build()
                    transformer.start(item, output.absolutePath)
                    continuation.invokeOnCancellation { Handler(Looper.getMainLooper()).post { transformer.cancel() } }
                } catch (error: Throwable) {
                    transformer?.cancel()
                    if (continuation.isActive) continuation.resumeWithException(error)
                }
            }
        }
}
