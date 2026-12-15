package com.photoindex.photo_index_app

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.security.MessageDigest
import java.util.Locale
import java.util.zip.CRC32
import java.util.zip.ZipFile
import org.junit.Assert.*
import org.junit.Test

class BackupArchiveTest {
    @Test fun pauseBlocksUntilResumeOrCancellation() {
        for (cancel in listOf(false, true)) {
            val transaction = BackupTransaction()
            assertTrue(transaction.setPaused(true))
            val worker = java.util.concurrent.FutureTask<Boolean> { transaction.checkpoint() }
            Thread(worker).apply { isDaemon = true }.start()
            assertThrows(java.util.concurrent.TimeoutException::class.java) {
                worker.get(50, java.util.concurrent.TimeUnit.MILLISECONDS)
            }
            if (cancel) assertTrue(transaction.cancel()) else assertTrue(transaction.setPaused(false))
            assertEquals(cancel, worker.get(2, java.util.concurrent.TimeUnit.SECONDS))
        }
    }

    private fun source(name: String, vararg bytes: Byte) = BackupSource(name, bytes.size.toLong()) {
        ByteArrayInputStream(bytes)
    }

    private fun assertReadFailure(code: String, source: BackupSource) {
        val error = assertThrows(BackupProblem::class.java) {
            BackupArchive.write(ByteArrayOutputStream(), listOf(source), { false }) {}
        }
        assertEquals(code, error.code)
        assertEquals(source.name, error.entry)
    }

    @Test fun roundTripPreservesMediaAndManifestWithCollidingNames() {
        val file = Files.createTempFile("caiyu-zip-test", ".zip").toFile()
        val payloads = listOf(byteArrayOf(-1, -40, -1, -39, 0, 0, 0, 8, 102, 116, 121, 112), byteArrayOf(4, 5), byteArrayOf(6, 7))
        val sources = listOf(source("实况.JPG", *payloads[0]), source("实况.jpg", *payloads[1]), source("备份说明.txt", *payloads[2]))
        val progress = mutableListOf<BackupProgress>()
        try {
            val size = BackupArchive.write(file.outputStream(), sources, { false }, progress::add)
            assertEquals(file.length(), size)
            ZipFile(file, Charsets.UTF_8).use { zip ->
                val entries = zip.entries().toList()
                assertEquals(listOf("实况.JPG", "实况 (2).jpg", "备份说明 (2).txt", "备份说明.txt"), entries.map { it.name })
                payloads.forEachIndexed { index, bytes ->
                    val entry = entries[index]
                    assertEquals(bytes.size.toLong(), entry.size)
                    assertArrayEquals(bytes, zip.getInputStream(entry).use { it.readBytes() })
                    assertEquals(CRC32().apply { update(bytes) }.value, entry.crc)
                }
                val manifest = zip.getInputStream(entries.last()).use { it.reader().readText() }
                assertTrue(manifest.contains("文件数：3"))
                assertTrue(manifest.contains("解压检查"))
            }
            assertEquals(BackupProgress(3, payloads.sumOf { it.size.toLong() }), progress.last())
            assertTrue(progress.zipWithNext().all { (before, after) -> before.done <= after.done && before.bytes <= after.bytes })
        } finally {
            file.delete()
        }
    }

    @Test fun pathsReservedNamesUnicodeAndThousandsOfDuplicatesAreSafe() {
        val names = BackupNames()
        val raw = listOf("../../照片.JPG", "C:\\Users\\IMG.jpg", "CON.txt", "lpt¹.mp4", "..", "\u0000.jpg", "A... ", "cafe\u0301.jpeg", "CAFÉ.jpeg")
        val entries = raw.map(names::add)
        assertTrue(entries.none { it.startsWith('.') || it.endsWith('.') || it.contains('/') || it.contains('\\') || it.contains(':') || it.contains('\u0000') })
        assertEquals("_CON.txt", entries[2])
        assertEquals("_lpt¹.mp4", entries[3])
        assertEquals("CAFÉ (2).jpeg", entries.last())
        val long = "📷".repeat(120) + ".jpeg"
        val duplicates = List(2000) { index -> names.add(if (index % 2 == 0) long else long.uppercase(Locale.ROOT)) }
        assertEquals(2000, duplicates.map { it.lowercase(Locale.ROOT) }.toSet().size)
        assertTrue(duplicates.all { it.toByteArray().size <= 240 && it.endsWith(".jpeg", ignoreCase = true) && '�' !in it })
    }

    @Test fun rejectsEmptyMissingAndRevokedSources() {
        assertReadFailure("backup_source", source("zero.jpg"))
        assertReadFailure("backup_source", BackupSource("gone.jpg", 12) { null })
        assertReadFailure("backup_permission", BackupSource("denied.jpg", 12) { throw SecurityException() })
        val empty = assertThrows(BackupProblem::class.java) {
            BackupArchive.write(ByteArrayOutputStream(), emptyList(), { false }) {}
        }
        assertEquals("backup_empty", empty.code)
    }

    @Test fun rejectsShortLongAndInterruptedReads() {
        assertReadFailure("backup_changed", BackupSource("short.jpg", 12) { byteArrayOf(1).inputStream() })
        assertReadFailure("backup_changed", BackupSource("long.jpg", 1) { byteArrayOf(1, 2).inputStream() })
        assertReadFailure("backup_source", BackupSource("unreadable.jpg", 2) {
            object : InputStream() {
                var reads = 0
                override fun read(): Int = if (reads++ == 0) 7 else throw IOException("read")
            }
        })
    }

    @Test fun cancellationDuringCopyDiscardsAndDoesNotOpenNextSource() {
        val transaction = BackupTransaction()
        var discarded = false
        var openedNext = false
        val error = assertThrows(BackupProblem::class.java) {
            transaction.run(
                write = {
                    BackupArchive.write(ByteArrayOutputStream(), listOf(
                        source("photo.jpg", 1, 2),
                        BackupSource("movie.mp4", 1) { openedNext = true; byteArrayOf(1).inputStream() },
                    ), transaction::isCancelled) { if (it.bytes > 0) transaction.cancel() }
                },
                publish = { fail("cancelled archive published"); true },
                discard = { discarded = true },
            )
        }
        assertEquals("backup_cancelled", error.code)
        assertTrue(discarded)
        assertFalse(openedNext)
    }

    @Test fun onlyPublishesAfterSuccessfulWriteAndCancellationBoundary() {
        val transaction = BackupTransaction()
        val events = mutableListOf<String>()
        assertEquals(1, transaction.run(
            write = { events.add("write"); 1 },
            publish = { events.add("publish"); assertFalse(transaction.cancel()); true },
            discard = { events.add("discard") },
        ))
        assertEquals(listOf("write", "publish"), events)
        val late = BackupTransaction()
        val error = assertThrows(BackupProblem::class.java) {
            late.run(write = { late.cancel() }, publish = { fail(); true }, discard = { events.add("discard") })
        }
        assertEquals("backup_cancelled", error.code)
        assertEquals("discard", events.last())
    }

    @Test fun failedOutputAndPublishBothDiscardPendingArchive() {
        val outputError = IOException("output is full")
        var discarded = 0
        assertSame(outputError, assertThrows(IOException::class.java) {
            BackupTransaction().run(
                write = {
                    val output = object : OutputStream() {
                        override fun write(value: Int) { throw outputError }
                    }
                    BackupArchive.write(output, listOf(source("photo.jpg", 1)), { false }) {}
                },
                publish = { fail(); true }, discard = { discarded++ },
            )
        })
        val failedPublish = assertThrows(BackupProblem::class.java) {
            BackupTransaction().run(write = { 1 }, publish = { false }, discard = { discarded++ })
        }
        assertEquals("backup_write", failedPublish.code)
        assertEquals(2, discarded)
    }

    @Test fun streamsLargerThanSmallTestHeapAndVerifiesDigest() {
        val size = 96L * 1024 * 1024
        val expected = MessageDigest.getInstance("SHA-256")
        val source = BackupSource("large.mp4", size) {
            object : InputStream() {
                var position = 0L
                override fun read(): Int = error("bulk reads expected")

                override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
                    if (position == size) return -1
                    val count = minOf(size - position, length.toLong()).toInt()
                    bytes.fill((position / 131072).toByte(), offset, offset + count)
                    expected.update(bytes, offset, count)
                    position += count
                    return count
                }
            }
        }
        val file = Files.createTempFile("caiyu-large-zip-test", ".zip").toFile()
        try {
            BackupArchive.write(file.outputStream(), listOf(source), { false }) {}
            ZipFile(file).use { zip ->
                val entry = zip.getEntry("large.mp4")
                val actual = MessageDigest.getInstance("SHA-256")
                assertEquals(size, entry.size)
                zip.getInputStream(entry).use { input ->
                    val bytes = ByteArray(131072)
                    while (true) {
                        val read = input.read(bytes)
                        if (read < 0) break
                        actual.update(bytes, 0, read)
                    }
                }
                assertArrayEquals(expected.digest(), actual.digest())
            }
        } finally {
            file.delete()
        }
    }
}
