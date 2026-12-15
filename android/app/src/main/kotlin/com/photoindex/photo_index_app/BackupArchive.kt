package com.photoindex.photo_index_app

import java.io.FilterOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.text.Normalizer
import java.util.Locale
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

internal class BackupProblem(val code: String, val entry: String? = null) : IOException(code)

internal data class BackupSource(val name: String, val size: Long, val open: () -> InputStream?)

internal data class BackupProgress(val done: Int, val bytes: Long)

internal class BackupTransaction {
    private enum class Phase { WRITING, CANCELLED, PUBLISHING }
    private val phase = AtomicReference(Phase.WRITING)

    private val gate = Object()
    private var paused = false

    fun setPaused(value: Boolean): Boolean = synchronized(gate) {
        if (phase.get() != Phase.WRITING) return@synchronized false
        paused = value
        if (!value) gate.notifyAll()
        true
    }

    fun cancel(): Boolean = synchronized(gate) {
        val accepted = phase.compareAndSet(Phase.WRITING, Phase.CANCELLED)
        gate.notifyAll()
        accepted
    }

    fun checkpoint(): Boolean = synchronized(gate) {
        while (paused && !isCancelled()) gate.wait()
        isCancelled()
    }
    fun isCancelled(): Boolean = phase.get() == Phase.CANCELLED

    fun <Result> run(write: () -> Result, publish: () -> Boolean, discard: () -> Unit): Result {
        var published = false
        try {
            if (isCancelled()) throw BackupProblem("backup_cancelled")
            val result = write()
            synchronized(gate) {
                if (checkpoint() || !phase.compareAndSet(Phase.WRITING, Phase.PUBLISHING)) {
                    throw BackupProblem("backup_cancelled")
                }
            }
            published = publish()
            if (!published) throw BackupProblem("backup_write")
            return result
        } finally {
            if (!published) runCatching(discard)
        }
    }
}

internal class BackupNames {
    private val used = HashSet<String>()
    private val next = HashMap<String, Int>()

    private fun key(name: String) = Normalizer.normalize(name, Normalizer.Form.NFC)
        .lowercase(Locale.ROOT)

    private fun trimToBytes(value: String, limit: Int): String {
        var end = 0
        var remaining = limit
        while (end < value.length) {
            val chars = Character.charCount(value.codePointAt(end))
            val length = value.substring(end, end + chars).toByteArray().size
            if (length > remaining) break
            remaining -= length
            end += chars
        }
        return value.substring(0, end)
    }

    fun add(raw: String): String {
        val clean = Normalizer.normalize(raw, Normalizer.Form.NFC)
            .replace(Regex("[\\p{Cc}\\p{Cf}\\\\/:*?\"<>|]"), "_")
            .trim().trimEnd { it == '.' || it.isWhitespace() }.trimStart('.')
        val name = clean.ifBlank { "文件" }
        val dot = name.lastIndexOf('.')
        val extension = if (dot > 0) trimToBytes(name.substring(dot), 32) else ""
        var stem = (if (dot > 0) name.substring(0, dot) else name).trimEnd('.', ' ')
        if (stem.substringBefore('.').matches(Regex("(?i)CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³]"))) {
            stem = "_$stem"
        }
        val base = trimToBytes(stem, 240 - extension.toByteArray().size) + extension
        if (used.add(key(base))) return base
        val baseKey = key(base)
        var index = next[baseKey] ?: 2
        while (true) {
            val suffix = " ($index)$extension"
            val candidate = trimToBytes(stem, 240 - suffix.toByteArray().size) + suffix
            index++
            if (used.add(key(candidate))) {
                next[baseKey] = index
                return candidate
            }
        }
    }
}

internal object BackupArchive {
    fun write(
        output: OutputStream,
        sources: List<BackupSource>,
        cancelled: () -> Boolean,
        progress: (BackupProgress) -> Unit,
    ): Long {
        val sink = object : FilterOutputStream(output) {
            var count = 0L

            override fun write(value: Int) {
                out.write(value)
                count++
            }

            override fun write(bytes: ByteArray, offset: Int, length: Int) {
                out.write(bytes, offset, length)
                count += length
            }
        }
        ZipOutputStream(sink.buffered(128 * 1024), Charsets.UTF_8).use { zip ->
            if (sources.isEmpty()) throw BackupProblem("backup_empty")
            val names = BackupNames()
            val manifestName = names.add("备份说明.txt")
            val buffer = ByteArray(128 * 1024)
            var bytes = 0L
            zip.setLevel(Deflater.NO_COMPRESSION)
            sources.forEachIndexed { index, source ->
                if (cancelled()) throw BackupProblem("backup_cancelled")
                val name = names.add(source.name)
                val input = try {
                    source.open() ?: throw BackupProblem("backup_source", name)
                } catch (_: SecurityException) {
                    throw BackupProblem("backup_permission", name)
                } catch (_: IOException) {
                    throw BackupProblem("backup_source", name)
                }
                input.use {
                    zip.putNextEntry(ZipEntry(name))
                    var copied = 0L
                    while (true) {
                        if (cancelled()) throw BackupProblem("backup_cancelled")
                        val count = try {
                            val read = input.read(buffer)
                            if (read != 0) read else {
                                val byte = input.read()
                                if (byte < 0) -1 else {
                                    buffer[0] = byte.toByte()
                                    1
                                }
                            }
                        } catch (_: SecurityException) {
                            throw BackupProblem("backup_permission", name)
                        } catch (_: IOException) {
                            throw BackupProblem("backup_source", name)
                        }
                        if (count < 0) break
                        copied += count
                        if (source.size > 0 && copied > source.size) throw BackupProblem("backup_changed", name)
                        zip.write(buffer, 0, count)
                        bytes += count
                        progress(BackupProgress(index, bytes))
                    }
                    if (copied == 0L || (source.size > 0 && copied != source.size)) {
                        throw BackupProblem(if (copied == 0L) "backup_source" else "backup_changed", name)
                    }
                    zip.closeEntry()
                }
                progress(BackupProgress(index + 1, bytes))
            }
            if (cancelled()) throw BackupProblem("backup_cancelled")
            zip.putNextEntry(ZipEntry(manifestName))
            zip.write(("菜鱼照片小助手 · 本地备份\n文件数：${sources.size}\n" +
                "\n收录本次有权访问的照片和视频。应用不转码、不删除原件。\n" +
                "系统可能隐藏定位等受保护的元数据；ZIP 未加密，请妥善保存。\n" +
                "删除手机上的原件前，请把 ZIP 转存到其他设备或存储，并解压检查。\n")
                .toByteArray(Charsets.UTF_8))
            zip.closeEntry()
        }
        return sink.count
    }
}
