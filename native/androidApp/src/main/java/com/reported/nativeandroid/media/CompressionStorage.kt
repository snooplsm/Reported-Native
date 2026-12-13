package com.reported.nativeandroid.media

import android.content.Context
import android.net.Uri
import android.os.StatFs
import java.io.File

internal object CompressionStorage {
    fun requireSpace(inputBytes: Long, availableBytes: Long) {
        check(inputBytes > 0 && availableBytes >= 0) {
            "Could not check storage for this file. Your original and report have been kept."
        }
        check(availableBytes >= inputBytes) {
            val missingMb = (inputBytes - availableBytes - 1) / 1_000_000 + 1
            "Not enough storage to compress this file. Free up at least $missingMb MB and retry. Your original and report have been kept."
        }
    }

    fun availableBytes(context: Context): Long = StatFs(context.cacheDir.absolutePath).availableBytes
    fun requireSpace(context: Context, inputBytes: Long) = requireSpace(inputBytes, availableBytes(context))

    /** Resolve without staging a second input copy in the cache. Call on IO. */
    fun inputBytes(context: Context, uri: Uri): Long {
        if (uri.scheme == "file" || uri.scheme.isNullOrEmpty()) {
            return File(checkNotNull(uri.path)).length().also { check(it > 0) { "Could not read media size. Your original has been kept." } }
        }
        val size = runCatching { context.contentResolver.openFileDescriptor(uri, "r")?.use { it.statSize } }.getOrNull()
        if (size != null && size > 0) return size
        return context.contentResolver.openInputStream(uri)?.use { input ->
            val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
            var count = 0L
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                count = Math.addExact(count, read.toLong())
            }
            count
        } ?: error("Could not read media size. Your original has been kept.")
    }
}
