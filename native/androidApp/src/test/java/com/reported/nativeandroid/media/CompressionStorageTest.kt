package com.reported.nativeandroid.media

import org.junit.Assert.*
import org.junit.Test

class CompressionStorageTest {
    @Test fun exactInputSizeIsEnough() = CompressionStorage.requireSpace(24_574_026L, 24_574_026L)
    @Test fun extraSpaceIsEnough() = CompressionStorage.requireSpace(24_574_026L, 50_000_000L)
    @Test fun oneByteShortIsRejected() {
        val error = runCatching { CompressionStorage.requireSpace(24_574_026L, 24_574_025L) }.exceptionOrNull()
        assertTrue(error is IllegalStateException)
        assertTrue(error!!.message!!.contains("1 MB"))
    }
    @Test fun shortageRoundsUpInMegabytes() {
        val error = runCatching { CompressionStorage.requireSpace(31_000_001L, 10_000_000L) }.exceptionOrNull()
        assertTrue(error!!.message!!.contains("22 MB"))
    }
    @Test fun unknownSpaceOrSizeIsRejected() {
        assertTrue(runCatching { CompressionStorage.requireSpace(100L, -1L) }.isFailure)
        assertTrue(runCatching { CompressionStorage.requireSpace(-1L, 100L) }.isFailure)
        assertTrue(runCatching { CompressionStorage.requireSpace(0L, 100L) }.isFailure)
    }
    @Test fun largeFilesDoNotOverflow() {
        assertTrue(runCatching { CompressionStorage.requireSpace(Long.MAX_VALUE, 0L) }.exceptionOrNull() is IllegalStateException)
    }
}
