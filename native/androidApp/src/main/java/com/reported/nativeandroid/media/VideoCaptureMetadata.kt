@file:androidx.annotation.OptIn(markerClass = [androidx.media3.common.util.UnstableApi::class])

package com.reported.nativeandroid.media

import android.content.Context
import android.net.Uri
import androidx.media3.common.MediaItem
import androidx.media3.container.MdtaMetadataEntry
import androidx.media3.container.Mp4LocationData
import androidx.media3.inspector.MetadataRetriever
import java.util.Locale
import java.util.concurrent.TimeUnit

/** QuickTime capture fields that Android's platform retriever may omit. Call on IO. */
internal object VideoCaptureMetadata {
    data class Fields(val location: String? = null, val date: String? = null)

    fun read(context: Context, uri: Uri): Fields = runCatching {
        MetadataRetriever.Builder(context, MediaItem.fromUri(uri)).build().use { reader ->
            val tracks = reader.retrieveTrackGroups().get(15, TimeUnit.SECONDS)
            var location: String? = null
            var date: String? = null
            for (group in 0 until tracks.length) {
                val metadata = tracks[group].getFormat(0).metadata ?: continue
                for (index in 0 until metadata.length()) {
                    when (val entry = metadata[index]) {
                        is MdtaMetadataEntry -> when (entry.key) {
                            "com.apple.quicktime.location.ISO6709" -> location = entry.value.toString(Charsets.UTF_8)
                            "com.apple.quicktime.creationdate" -> date = entry.value.toString(Charsets.UTF_8)
                        }
                        is Mp4LocationData -> if (location == null) {
                            location = String.format(Locale.US, "%+.6f%+.6f/", entry.latitude, entry.longitude)
                        }
                    }
                }
            }
            Fields(location, date)
        }
    }.getOrDefault(Fields())
}
