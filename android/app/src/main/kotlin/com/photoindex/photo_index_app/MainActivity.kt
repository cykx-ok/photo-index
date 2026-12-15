package com.photoindex.photo_index_app

import android.Manifest
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.storage.StorageManager
import android.provider.MediaStore
import android.system.ErrnoException
import android.system.OsConstants
import android.util.Size
import androidx.exifinterface.media.ExifInterface
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference

class MainActivity : FlutterActivity() {

    private val channelName = "photoindex/media"
    private val pool = Executors.newFixedThreadPool(6)
    private val main = Handler(Looper.getMainLooper())
    private var pendingPermission: MethodChannel.Result? = null
    private val activeBackup = AtomicReference<BackupTransaction?>(null)
    override fun onDestroy() {
        activeBackup.get()?.cancel()
        super.onDestroy()
    }
    private val faceEngine by lazy { FaceEngine(this) }
    // 人脸特征缓存：键 = id:lastModified，值 = 该图所有人脸的框+512 维向量。
    // Mac 版也是「算一次存起来」，重扫只做聚类，不然三千张要跑一小时。
    private val faceCacheFile by lazy { java.io.File(filesDir, "face_cache.json") }
    private val faceCache: org.json.JSONObject by lazy {
        try {
            if (faceCacheFile.exists()) org.json.JSONObject(faceCacheFile.readText()) else org.json.JSONObject()
        } catch (t: Throwable) {
            org.json.JSONObject()
        }
    }
    private var faceCacheDirty = 0

    // 轻量 KV：人物名字、主题等小设置，全部落在 files/kv.json
    private val kvFile by lazy { java.io.File(filesDir, "kv.json") }
    private val kvMap: org.json.JSONObject by lazy {
        try {
            if (kvFile.exists()) org.json.JSONObject(kvFile.readText()) else org.json.JSONObject()
        } catch (t: Throwable) {
            org.json.JSONObject()
        }
    }
    private val permCode = 0x51

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val backupEvents = MethodChannel(messenger, "photoindex/backup")
        MethodChannel(messenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "permissions" -> result.success(permissionState())
                    "requestPermission" -> requestPermission(call.argument<Boolean>("force") ?: false, result)
                    "query" -> queryAsync(result)
                    "thumb" -> {
                        val id = (call.argument<Number>("id"))?.toLong() ?: -1L
                        val isVideo = call.argument<Boolean>("video") ?: false
                        val px = call.argument<Number>("px")?.toInt() ?: 512
                        thumbAsync(id, isVideo, px, result)
                    }
                    "open" -> {
                        val uri = call.argument<String>("uri")
                        val mime = call.argument<String>("mime") ?: "*/*"
                        if (uri == null) {
                            result.error("bad_args", "uri required", null)
                        } else {
                            try {
                                val i = Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(Uri.parse(uri), mime)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                startActivity(i)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("no_app", e.message, null)
                            }
                        }
                    }
                    "ocr" -> {
                        val id = (call.argument<Number>("id"))?.toLong() ?: -1L
                        val isVideo = call.argument<Boolean>("video") ?: false
                        ocrAsync(id, isVideo, result)
                    }
                    "kvGet" -> {
                        val k = call.argument<String>("key") ?: ""
                        pool.execute {
                            val v = synchronized(kvMap) { kvMap.optString(k, "") }
                            main.post { result.success(v) }
                        }
                    }
                    "kvSet" -> {
                        val k = call.argument<String>("key") ?: ""
                        val v = call.argument<String>("value") ?: ""
                        pool.execute {
                            try {
                                synchronized(kvMap) {
                                    kvMap.put(k, v)
                                    val tmp = java.io.File(filesDir, "kv.json.tmp")
                                    tmp.writeText(kvMap.toString())
                                    tmp.renameTo(kvFile)
                                }
                                main.post { result.success(true) }
                            } catch (t: Throwable) {
                                main.post { result.error("kv_failed", t.message, null) }
                            }
                        }
                    }
                    "faceFlush" -> {
                        pool.execute {
                            synchronized(faceCache) { flushFaceCache() }
                            main.post { result.success(true) }
                        }
                    }
                    "faceStatus" -> {
                        pool.execute {
                            val st = faceEngine.status()
                            main.post { result.success(st) }
                        }
                    }
                    "motionVideo" -> {
                        // 安卓的实况是「JPEG 尾巴里塞 MP4」，Dart 侧直接拆字节，这里不用给
                        result.success(null)
                    }
                    "faces" -> {
                        val id = (call.argument<Number>("id"))?.toLong() ?: -1L
                        val isVideo = call.argument<Boolean>("video") ?: false
                        val idStr = (call.argument<Number>("id"))?.toLong() ?: -1L
                        facesAsync(idStr, isVideo, result)
                    }
                    "compress" -> {
                        val uriStr = call.argument<String>("uri")
                        val maxDim = (call.argument<Number>("maxDim"))?.toInt() ?: 2048
                        val quality = (call.argument<Number>("quality"))?.toInt() ?: 80
                        val name = call.argument<String>("name") ?: "photo.jpg"
                        if (uriStr == null) {
                            result.error("bad_args", "uri required", null)
                        } else {
                            pool.execute {
                                try {
                                    val out = compressTo(Uri.parse(uriStr), maxDim, quality, name)
                                    main.post { result.success(out) }
                                } catch (e: Exception) {
                                    main.post { result.error("compress_failed", e.message, null) }
                                }
                            }
                        }
                    }
                    "cacheInfo" -> {
                        pool.execute {
                            try {
                                val dir = filesDir
                                fun safe(f: () -> Long): Long = try { f() } catch (t: Throwable) { 0L }
                                fun sz(n: String) = safe {
                                    java.io.File(dir, n).let { if (it.exists()) it.length() else 0L }
                                }
                                val unpacked = java.io.File(dir, "models").listFiles()?.sumOf { it.length() } ?: 0L
                                // 安装包里内置的权重也算「占用」，不然这里永远显示 0 B
                                val bundled = try {
                                    listOf("models/yunet.onnx", "models/w600k_r50.onnx").sumOf { n ->
                                        try { assets.openFd(n).length } catch (e: Exception) { 0L }
                                    }
                                } catch (e: Exception) { 0L }
                                val models = safe { unpacked + bundled }
                                val out = mapOf(
                                    "faceCache" to sz("face_cache.json"),
                                    "kv" to sz("kv.json"),
                                    "models" to models,
                                    "thumbs" to safe { thumbBytes() },
                                    "export" to safe { exportBytes() },
                                )
                                main.post { result.success(out) }
                            } catch (e: Exception) {
                                main.post { result.error("cache_failed", e.message, null) }
                            }
                        }
                    }
                    "clearCacheKind" -> {
                        val kind = call.argument<String>("kind") ?: "all"
                        pool.execute {
                            try {
                                val dir = filesDir
                                when (kind) {
                                    "face" -> java.io.File(dir, "face_cache.json").delete()
                                    "thumbs" -> thumbDir()?.listFiles()?.forEach { it.delete() }
                                    "kv" -> java.io.File(dir, "kv.json").delete()
                                    "export" -> clearExport()
                                    else -> {
                                        java.io.File(dir, "face_cache.json").delete()
                                        thumbDir()?.listFiles()?.forEach { it.delete() }
                                    }
                                }
                                main.post { result.success(true) }
                            } catch (e: Exception) {
                                main.post { result.error("clear_failed", e.message, null) }
                            }
                        }
                    }
                    "clearCacheFiles" -> {
                        pool.execute {
                            try {
                                java.io.File(filesDir, "face_cache.json").delete()
                                thumbDir()?.listFiles()?.forEach { it.delete() }
                                main.post { result.success(true) }
                            } catch (e: Exception) {
                                main.post { result.error("clear_failed", e.message, null) }
                            }
                        }
                    }
                    "exif" -> {
                        val uriStr = call.argument<String>("uri")
                        if (uriStr == null) {
                            result.error("bad_args", "uri required", null)
                        } else {
                            pool.execute {
                                try {
                                    val out = exifOf(Uri.parse(uriStr))
                                    main.post { result.success(out) }
                                } catch (e: Exception) {
                                    main.post { result.success(null) }
                                }
                            }
                        }
                    }
                    "backupZip" -> {
                        val uris = call.argument<List<String>>("uris") ?: emptyList()
                        val names = call.argument<List<String>>("names") ?: emptyList()
                        val sizes = call.argument<List<Number>>("sizes") ?: emptyList()
                        val zipName = call.argument<String>("zipName") ?: "backup.zip"
                        if (uris.isEmpty() || names.size != uris.size || sizes.size != uris.size) {
                            result.error("backup_empty", null, null)
                            return@setMethodCallHandler
                        }
                        val transaction = BackupTransaction()
                        if (!activeBackup.compareAndSet(null, transaction)) {
                            result.error("backup_busy", null, null)
                            return@setMethodCallHandler
                        }
                        pool.execute {
                            var lastProgress = -1000L
                            try {
                                val out = backupZip(uris, names, sizes, zipName, transaction) { progress ->
                                    val now = SystemClock.elapsedRealtime()
                                    if (now - lastProgress >= 350 || progress.done == uris.size) {
                                        lastProgress = now
                                        main.post {
                                            backupEvents.invokeMethod("progress", mapOf(
                                                "done" to progress.done, "bytes" to progress.bytes
                                            ))
                                        }
                                    }
                                }
                                main.post {
                                    activeBackup.compareAndSet(transaction, null)
                                    result.success(out)
                                }
                            } catch (error: Exception) {
                                val problem = error as? BackupProblem
                                val outOfSpace = generateSequence<Throwable>(error) { it.cause }.any {
                                    it is ErrnoException && (it.errno == OsConstants.ENOSPC || it.errno == OsConstants.EDQUOT)
                                }
                                val code = problem?.code ?: if (outOfSpace) "backup_space" else "backup_write"
                                main.post {
                                    activeBackup.compareAndSet(transaction, null)
                                    result.error(code, null, problem?.entry)
                                }
                            }
                        }
                    }
                    "pauseBackup" -> result.success(activeBackup.get()?.setPaused(call.argument<Boolean>("paused") == true) == true)
                    "cancelBackup" -> result.success(activeBackup.get()?.cancel() == true)
                    "tailBytes" -> {
                        val uriStr = call.argument<String>("uri")
                        val n = (call.argument<Number>("n"))?.toInt() ?: 65536
                        if (uriStr == null) {
                            result.error("bad_args", "uri required", null)
                        } else {
                            pool.execute {
                                try {
                                    val bytes = readTail(Uri.parse(uriStr), n)
                                    main.post { result.success(bytes) }
                                } catch (e: Exception) {
                                    main.post { result.error("tail_failed", e.message, null) }
                                }
                            }
                        }
                    }
                    "readBytes" -> {
                        val uriStr = call.argument<String>("uri")
                        if (uriStr == null) {
                            result.error("bad_args", "uri required", null)
                        } else {
                            pool.execute {
                                try {
                                    val bytes = contentResolver.openInputStream(Uri.parse(uriStr))
                                        ?.use { it.readBytes() }
                                    main.post { result.success(bytes) }
                                } catch (e: Exception) {
                                    main.post { result.error("read_failed", e.message, null) }
                                }
                            }
                        }
                    }
                    "requestNotify" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= 33 &&
                                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                                PackageManager.PERMISSION_GRANTED
                            ) {
                                requestPermissions(
                                    arrayOf(Manifest.permission.POST_NOTIFICATIONS), 8002
                                )
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "jobNotify" -> {
                        try {
                            val title = call.argument<String>("title") ?: "菜鱼照片小助手"
                            val text = call.argument<String>("text") ?: ""
                            val stop = call.argument<Boolean>("stop") == true
                            val finish = call.argument<Boolean>("finish") == true
                            val i = Intent(this, JobService::class.java).apply {
                                putExtra("title", title)
                                putExtra("text", text)
                                putExtra("done", call.argument<Int>("done") ?: 0)
                                putExtra("total", call.argument<Int>("total") ?: 0)
                                putExtra("stop", stop)
                                putExtra("finish", finish)
                            }
                            if (stop || finish) {
                                // 收尾直接在 Activity 里做：先补「完成」提示，再停服务。
                                // 不走 startForegroundService，免得踩「5 秒内没 startForeground」那条 ANR。
                                if (finish) JobNotify.postDone(this, title, text)
                                stopService(i)
                            } else if (Build.VERSION.SDK_INT >= 26) {
                                startForegroundService(i)
                            } else {
                                startService(i)
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "openPath" -> {
                        val path = call.argument<String>("path")
                        val mime = call.argument<String>("mime") ?: "*/*"
                        if (path == null) {
                            result.error("bad_args", "path required", null)
                        } else {
                            try {
                                val uri = if (path.startsWith("content://") || path.startsWith("file://"))
                                    Uri.parse(path) else Uri.fromFile(java.io.File(path))
                                val it = Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, mime)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(it)
                                result.success(true)
                            } catch (e: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    "saveBytes" -> {
                        val name = call.argument<String>("name") ?: "file"
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        val bytes = call.argument<ByteArray>("bytes")
                        val sub = call.argument<String>("folder") ?: "相册小帮手"
                        if (bytes == null) {
                            result.error("bad_args", "bytes required", null)
                        } else {
                            pool.execute {
                                try {
                                    val saved = saveToDownloads(name, mime, bytes, sub)
                                    main.post { result.success(saved) }
                                } catch (e: Exception) {
                                    main.post { result.error("save_failed", e.message, null) }
                                }
                            }
                        }
                    }
                    "share" -> {
                        val uris = call.argument<List<String>>("uris") ?: emptyList()
                        val mime = call.argument<String>("mime") ?: "*/*"
                        if (uris.isEmpty()) {
                            result.error("bad_args", "uris required", null)
                        } else {
                            try {
                                val parsed = uris.map { Uri.parse(it) }
                                val intent = if (parsed.size == 1) {
                                    Intent(Intent.ACTION_SEND).apply {
                                        type = mime
                                        putExtra(Intent.EXTRA_STREAM, parsed[0])
                                    }
                                } else {
                                    Intent(Intent.ACTION_SEND_MULTIPLE).apply {
                                        type = mime
                                        putParcelableArrayListExtra(
                                            Intent.EXTRA_STREAM,
                                            ArrayList(parsed)
                                        )
                                    }
                                }
                                intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                startActivity(Intent.createChooser(intent, "分享"))
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("share_failed", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun neededPerms(): Array<String> {
        return if (Build.VERSION.SDK_INT >= 33) {
            arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
        } else {
            arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
    }

    private fun permissionState(): Map<String, Any> {
        val perms = neededPerms()
        val granted = perms.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
        val partial = Build.VERSION.SDK_INT >= 34 &&
            checkSelfPermission("android.permission.READ_MEDIA_VISUAL_USER_SELECTED") == PackageManager.PERMISSION_GRANTED
        return mapOf("granted" to granted, "partial" to (partial && !granted), "sdk" to Build.VERSION.SDK_INT)
    }

    private fun requestPermission(force: Boolean, result: MethodChannel.Result) {
        val state = permissionState()
        if (!force && (state["granted"] == true || state["partial"] == true)) {
            result.success(state)
            return
        }
        pendingPermission = result
        requestPermissions(neededPerms(), permCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permCode) {
            val r = pendingPermission
            pendingPermission = null
            r?.success(permissionState())
        }
    }

    private var ocrClient: com.google.mlkit.vision.text.TextRecognizer? = null

    private fun facesAsync(id: Long, isVideo: Boolean, result: MethodChannel.Result) {
        pool.execute {
            try {
                val baseUri = if (isVideo) {
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                } else {
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                }
                val uri = Uri.withAppendedPath(baseUri, id.toString())
                val stamp = stampOf(uri)
                val key = "$id:$stamp"
                val hit = synchronized(faceCache) {
                    if (faceCache.has(key)) faceCache.optJSONArray(key) else null
                }
                if (hit != null) {
                    val faces = ArrayList<Map<String, Any>>(hit.length())
                    for (i in 0 until hit.length()) faces.add(faceFromJson(hit.getJSONObject(i)))
                    main.post { result.success(mapOf("faces" to faces, "cached" to true)) }
                    return@execute
                }
                val faces = faceEngine.scan(uri)
                val arr = org.json.JSONArray()
                for (f in faces) arr.put(faceToJson(f))
                synchronized(faceCache) {
                    faceCache.put(key, arr)
                    faceCacheDirty++
                    if (faceCacheDirty % 10 == 0) flushFaceCache()
                }
                main.post { result.success(mapOf("faces" to faces, "cached" to false)) }
            } catch (t: Throwable) {
                // 只在 Debug 包里留堆栈，正式包不往 logcat 写诊断信息（错误照旧回给 Dart 层）
                if (BuildConfig.DEBUG) android.util.Log.e("FaceEngine", "scan fail", t)
                main.post {
                    result.error(
                        if (t.message?.contains("缺特征模型") == true) "no_model" else "face_failed",
                        t.message, null
                    )
                }
            }
        }
    }

    private fun stampOf(uri: Uri): Long {
        try {
            contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DATE_MODIFIED), null, null, null)
                ?.use { c -> if (c.moveToFirst()) return c.getLong(0) }
        } catch (_: Throwable) {
        }
        return 0L
    }

    private fun faceToJson(f: Map<String, Any>): org.json.JSONObject {
        val o = org.json.JSONObject()
        o.put("x", (f["x"] as Number).toDouble())
        o.put("y", (f["y"] as Number).toDouble())
        o.put("w", (f["w"] as Number).toDouble())
        o.put("h", (f["h"] as Number).toDouble())
        o.put("score", (f["score"] as Number).toDouble())
        o.put("px", (f["px"] as Number).toDouble())
        val v = f["vec"] as DoubleArray
        val sb = StringBuilder(v.size * 9)
        for (i in v.indices) {
            if (i > 0) sb.append(',')
            sb.append(String.format(java.util.Locale.US, "%.6f", v[i]))
        }
        o.put("vec", sb.toString()) // 存成字符串，省得解析几千个 JSON 数字
        return o
    }

    private fun faceFromJson(o: org.json.JSONObject): Map<String, Any> {
        val m = HashMap<String, Any>()
        m["x"] = o.getDouble("x")
        m["y"] = o.getDouble("y")
        m["w"] = o.getDouble("w")
        m["h"] = o.getDouble("h")
        m["score"] = o.getDouble("score")
        m["px"] = o.getDouble("px")
        val parts = o.getString("vec").split(',')
        val v = DoubleArray(parts.size)
        for (i in parts.indices) v[i] = parts[i].toDouble()
        m["vec"] = v
        return m
    }

    private fun flushFaceCache() {
        try {
            val tmp = java.io.File(filesDir, "face_cache.json.tmp")
            tmp.writeText(faceCache.toString())
            tmp.renameTo(faceCacheFile)
        } catch (_: Throwable) {
        }
    }

    private fun thumbDir(): java.io.File? {
        val d = java.io.File(filesDir, "thumbs")
        if (!d.exists()) d.mkdirs()
        return d
    }

    private fun clearExport(): Int {
        var n = 0
        try {
            val cols = arrayOf(MediaStore.MediaColumns._ID)
            val sel = "${MediaStore.MediaColumns.RELATIVE_PATH} LIKE ?"
            val args = arrayOf("Download/相册小帮手/导出%")
            contentResolver.query(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI, cols, sel, args, null
            )?.use { c ->
                while (c.moveToNext()) {
                    val id = c.getLong(0)
                    val uri = android.content.ContentUris.withAppendedId(
                        MediaStore.Downloads.EXTERNAL_CONTENT_URI, id
                    )
                    if (contentResolver.delete(uri, null, null) > 0) n++
                }
            }
        } catch (_: Exception) {
        }
        return n
    }

    private fun exportBytes(): Long {
        val root = java.io.File(
            android.os.Environment.getExternalStoragePublicDirectory(
                android.os.Environment.DIRECTORY_DOWNLOADS
            ), "相册小帮手/导出"
        )
        return root.listFiles()?.sumOf { it.length() } ?: 0L
    }

    private fun thumbBytes(): Long = thumbDir()?.listFiles()?.sumOf { it.length() } ?: 0L

    private fun exifOf(uri: Uri): Map<String, Any?> {
        val m = HashMap<String, Any?>()
        contentResolver.openInputStream(uri)?.use { ins ->
            val e = ExifInterface(ins)
            m["make"] = e.getAttribute(ExifInterface.TAG_MAKE)
            m["model"] = e.getAttribute(ExifInterface.TAG_MODEL)
            val lat = e.latLong
            if (lat != null && lat.size == 2) {
                m["lat"] = lat[0]
                m["lon"] = lat[1]
            }
            m["w"] = e.getAttribute(ExifInterface.TAG_IMAGE_WIDTH)
            m["h"] = e.getAttribute(ExifInterface.TAG_IMAGE_LENGTH)
            m["lens"] = e.getAttribute(ExifInterface.TAG_LENS_MODEL)
            m["fnum"] = e.getAttribute(ExifInterface.TAG_F_NUMBER)
            m["exposure"] = e.getAttribute(ExifInterface.TAG_EXPOSURE_TIME)
            m["iso"] = e.getAttribute(ExifInterface.TAG_ISO_SPEED_RATINGS)
            m["focal"] = e.getAttribute(ExifInterface.TAG_FOCAL_LENGTH)
            m["taken"] = e.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL)
            m["software"] = e.getAttribute(ExifInterface.TAG_SOFTWARE)
            if (lat != null && lat.size == 2) {
                m["place"] = placeOf(lat[0], lat[1])
            }
        }
        return m
    }

    /// 经纬度反查地名（Geocoder 走系统能力，离线时会返回空，UI 退回显示坐标）
    private fun placeOf(lat: Double, lon: Double): String? {
        return try {
            @Suppress("DEPRECATION")
            val list = android.location.Geocoder(this, java.util.Locale.CHINA)
                .getFromLocation(lat, lon, 1)
            val a = list?.firstOrNull() ?: return null
            val parts = listOfNotNull(
                a.countryName?.takeIf { it.isNotBlank() },
                a.adminArea?.takeIf { it.isNotBlank() },
                a.locality?.takeIf { it.isNotBlank() && it != a.adminArea },
                a.subLocality?.takeIf { it.isNotBlank() && it != a.locality },
                a.featureName?.takeIf { it.isNotBlank() },
            ).distinct()
            if (parts.isEmpty()) null else parts.joinToString(" · ")
        } catch (_: Exception) {
            null
        } catch (_: Throwable) {
            null
        }
    }

    private fun compressTo(uri: Uri, maxDim: Int, quality: Int, name: String): Map<String, Any> {
        val opts = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        contentResolver.openInputStream(uri)?.use {
            android.graphics.BitmapFactory.decodeStream(it, null, opts)
        }
        var sample = 1
        val longest = maxOf(opts.outWidth, opts.outHeight)
        while (longest / (sample * 2) >= maxDim) sample *= 2
        val decodeOpts = android.graphics.BitmapFactory.Options().apply {
            inSampleSize = sample
        }
        var bmp = contentResolver.openInputStream(uri)?.use {
            android.graphics.BitmapFactory.decodeStream(it, null, decodeOpts)
        } ?: throw IllegalStateException("decode failed")
        val l = maxOf(bmp.width, bmp.height)
        if (l > maxDim) {
            val scale = maxDim.toFloat() / l
            val nb = Bitmap.createScaledBitmap(
                bmp, (bmp.width * scale).toInt().coerceAtLeast(1),
                (bmp.height * scale).toInt().coerceAtLeast(1), true
            )
            if (nb !== bmp) bmp.recycle()
            bmp = nb
        }
        val bos = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.JPEG, quality, bos)
        val w = bmp.width
        val h = bmp.height
        bmp.recycle()
        val bytes = bos.toByteArray()
        val path = saveToDownloads(name, "image/jpeg", bytes, "相册小帮手/导出")
        return mapOf(
            "path" to path, "bytes" to bytes.size, "width" to w, "height" to h
        )
    }

    private fun backupZip(
        uris: List<String>, names: List<String>, sizes: List<Number>, zipName: String,
        transaction: BackupTransaction, progress: (BackupProgress) -> Unit,
    ): Map<String, Any> {
        if (Build.VERSION.SDK_INT < 29) throw BackupProblem("backup_unsupported")
        val storage = getSystemService(StorageManager::class.java)
        val allocatable = runCatching {
            val uuid = storage.getUuidForPath(Environment.getExternalStorageDirectory())
            storage.getAllocatableBytes(uuid)
        }.getOrNull()
        if (allocatable != null && sizes.sumOf { it.toLong().coerceAtLeast(0L) } >= allocatable) {
            throw BackupProblem("backup_space")
        }
        if (transaction.isCancelled()) throw BackupProblem("backup_cancelled")
        val resolver = contentResolver
        val name = BackupNames().add(zipName)
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, "application/zip")
            put(MediaStore.MediaColumns.RELATIVE_PATH, "Download/相册小帮手/备份")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
            ?: throw BackupProblem("backup_write")
        return transaction.run(
            write = {
                val sources = uris.indices.map { index ->
                    BackupSource(names[index], sizes[index].toLong()) {
                        val source = Uri.parse(uris[index])
                        if (source.scheme != "content" || source.authority != MediaStore.AUTHORITY) {
                            throw BackupProblem("backup_source")
                        }
                        openBackupSource(source)
                    }
                }
                val output = resolver.openOutputStream(uri, "w") ?: throw BackupProblem("backup_write")
                val written = BackupArchive.write(output, sources, transaction::checkpoint, progress)
                val bytes = resolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: -1L
                if (bytes != written) throw BackupProblem("backup_write")
                val actualName = resolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: name
                mapOf("path" to uri.toString(), "name" to actualName, "bytes" to bytes, "count" to uris.size)
            },
            publish = {
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null) == 1
            },
            discard = { resolver.delete(uri, null, null) },
        )
    }

    private fun openBackupSource(uri: Uri): InputStream? {
        if (Build.VERSION.SDK_INT < 31) return contentResolver.openInputStream(uri)
        val options = Bundle().apply { putBoolean(MediaStore.EXTRA_ACCEPT_ORIGINAL_MEDIA_FORMAT, true) }
        return contentResolver.openTypedAssetFileDescriptor(uri, "*/*", options)?.let { asset ->
            try {
                asset.createInputStream()
            } catch (error: Exception) {
                runCatching { asset.close() }
                throw error
            }
        }
    }

    private fun readTail(uri: Uri, n: Int): ByteArray? {
        if (n <= 0) return null
        contentResolver.openFileDescriptor(uri, "r")?.use { pfd ->
            val len = pfd.statSize
            if (len <= 0) return null
            val start = if (len > n) len - n else 0L
            java.io.FileInputStream(pfd.fileDescriptor).use { fis ->
                val ch = fis.channel
                ch.position(start)
                val buf = java.nio.ByteBuffer.allocate((len - start).toInt())
                while (buf.hasRemaining()) {
                    if (ch.read(buf) < 0) break
                }
                val out = ByteArray(buf.position())
                buf.flip()
                buf.get(out)
                return out
            }
        }
        return null
    }

    private fun ocrAsync(id: Long, isVideo: Boolean, result: MethodChannel.Result) {
        pool.execute {
            try {
                val baseUri = if (isVideo) {
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                } else {
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                }
                val uri = Uri.withAppendedPath(baseUri, id.toString())
                val image = com.google.mlkit.vision.common.InputImage.fromFilePath(context, uri)
                val client = ocrClient ?: com.google.mlkit.vision.text.TextRecognition.getClient(
                    com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions.Builder().build()
                ).also { ocrClient = it }
                client.process(image)
                    .addOnSuccessListener { text ->
                        val blocks = ArrayList<HashMap<String, Any>>()
                        for (b in text.textBlocks) {
                            val r = b.boundingBox
                            val m = HashMap<String, Any>()
                            m["text"] = b.text
                            m["x"] = r?.left ?: 0
                            m["y"] = r?.top ?: 0
                            m["w"] = r?.width() ?: 0
                            m["h"] = r?.height() ?: 0
                            blocks.add(m)
                        }
                        result.success(mapOf("text" to text.text, "blocks" to blocks))
                    }
                    .addOnFailureListener { e ->
                        result.error("ocr_failed", e.message, null)
                    }
            } catch (e: Exception) {
                main.post { result.error("ocr_failed", e.message, null) }
            }
        }
    }

    private fun saveToDownloads(name: String, mime: String, bytes: ByteArray, sub: String): String {
        if (Build.VERSION.SDK_INT >= 29) {
            val values = android.content.ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "Download/" + sub)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("insert failed")
            contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            return uri.toString()
        }
        val dir = java.io.File(
            android.os.Environment.getExternalStoragePublicDirectory(
                android.os.Environment.DIRECTORY_DOWNLOADS
            ),
            sub
        )
        dir.mkdirs()
        val f = java.io.File(dir, name)
        f.writeBytes(bytes)
        return f.absolutePath
    }

    private fun baseCols(isVideo: Boolean): ArrayList<String> {
        val cols = arrayListOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.MIME_TYPE,
            MediaStore.MediaColumns.DATE_TAKEN,
            MediaStore.MediaColumns.DATE_ADDED,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.WIDTH,
            MediaStore.MediaColumns.HEIGHT,
            MediaStore.MediaColumns.BUCKET_DISPLAY_NAME,
            "relative_path"
        )
        if (isVideo) cols.add("duration")
        return cols
    }

    private fun runQueryOn(
        collection: Uri,
        proj: Array<String>,
        isVideo: Boolean
    ): ArrayList<HashMap<String, Any>>? {
        val out = ArrayList<HashMap<String, Any>>()
        try {
            contentResolver.query(collection, proj, null, null, null)?.use { c ->
                val iId = c.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
                val iName = c.getColumnIndex(MediaStore.MediaColumns.DISPLAY_NAME)
                val iMime = c.getColumnIndex(MediaStore.MediaColumns.MIME_TYPE)
                val iTaken = c.getColumnIndex(MediaStore.MediaColumns.DATE_TAKEN)
                val iAdded = c.getColumnIndex(MediaStore.MediaColumns.DATE_ADDED)
                val iSize = c.getColumnIndex(MediaStore.MediaColumns.SIZE)
                val iW = c.getColumnIndex(MediaStore.MediaColumns.WIDTH)
                val iH = c.getColumnIndex(MediaStore.MediaColumns.HEIGHT)
                val iBucket = c.getColumnIndex(MediaStore.MediaColumns.BUCKET_DISPLAY_NAME)
                val iDur = c.getColumnIndex("duration")
                val iMotion = c.getColumnIndex("is_motion_photo")
                val iRel = c.getColumnIndex("relative_path")
                val baseUri = if (isVideo) {
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                } else {
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                }
                while (c.moveToNext()) {
                    val id = c.getLong(iId)
                    // 跳过本应用自己导出的副本（下载/相册小帮手/...），免得越导越多
                    if (iRel >= 0) {
                        val rel = c.getString(iRel) ?: ""
                        if (rel.startsWith("Download/相册小帮手")) continue
                    }
                    var taken = if (iTaken >= 0) c.getLong(iTaken) else 0L
                    if (taken <= 0 && iAdded >= 0) taken = c.getLong(iAdded) * 1000L
                    val m = HashMap<String, Any>()
                    m["id"] = id
                    m["uri"] = Uri.withAppendedPath(baseUri, id.toString()).toString()
                    m["name"] = if (iName >= 0) (c.getString(iName) ?: "") else ""
                    m["mime"] = if (iMime >= 0) {
                        c.getString(iMime) ?: ""
                    } else if (isVideo) {
                        "video/*"
                    } else {
                        "image/*"
                    }
                    m["date"] = taken
                    m["size"] = if (iSize >= 0) c.getLong(iSize) else 0L
                    m["w"] = if (iW >= 0) c.getInt(iW) else 0
                    m["h"] = if (iH >= 0) c.getInt(iH) else 0
                    m["bucket"] = if (iBucket >= 0) (c.getString(iBucket) ?: "") else ""
                    m["video"] = isVideo
                    m["duration"] = if (isVideo && iDur >= 0) c.getLong(iDur) else 0L
                    m["motion"] = iMotion >= 0 && c.getInt(iMotion) == 1
                    out.add(m)
                }
            }
            return out
        } catch (e: IllegalArgumentException) {
            return null
        } catch (e: Exception) {
            return null
        }
    }

    private fun loadItems(): ArrayList<HashMap<String, Any>> {
        val images = arrayListOf<HashMap<String, Any>>()
        val vids = arrayListOf<HashMap<String, Any>>()
        val imgBase = baseCols(false)
        val candidates = listOf(
            (imgBase + "is_motion_photo").toTypedArray(),
            imgBase.toTypedArray()
        )
        for (p in candidates) {
            val r = runQueryOn(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, p, false)
            if (r != null) {
                images.addAll(r)
                break
            }
        }
        val vr = runQueryOn(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, baseCols(true).toTypedArray(), true)
        if (vr != null) vids.addAll(vr)
        val all = ArrayList<HashMap<String, Any>>(images.size + vids.size)
        all.addAll(images)
        all.addAll(vids)
        all.sortWith(compareByDescending { (it["date"] as? Long) ?: 0L })
        return all
    }

    private fun queryAsync(result: MethodChannel.Result) {
        pool.execute {
            try {
                val list = loadItems()
                main.post { result.success(list) }
            } catch (e: Exception) {
                main.post { result.error("query_failed", e.message, null) }
            }
        }
    }

    private fun decodeSampled(uri: Uri, px: Int): Bitmap? {
        return try {
            val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            contentResolver.openInputStream(uri)?.use {
                android.graphics.BitmapFactory.decodeStream(it, null, bounds)
            }
            var sample = 1
            val longest = maxOf(bounds.outWidth, bounds.outHeight)
            while (longest / sample > px * 2) sample *= 2
            val opts = android.graphics.BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.RGB_565
            }
            contentResolver.openInputStream(uri)?.use {
                android.graphics.BitmapFactory.decodeStream(it, null, opts)
            }
        } catch (e: Exception) {
            null
        }
    }

    private fun retrieverFrame(uri: Uri): Bitmap? {
        val mmr = MediaMetadataRetriever()
        return try {
            mmr.setDataSource(context, uri)
            mmr.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
        } catch (e: Exception) {
            null
        } finally {
            runCatching { mmr.release() }
        }
    }

    private fun thumbAsync(id: Long, isVideo: Boolean, px: Int, result: MethodChannel.Result) {
        pool.execute {
            var bmp: Bitmap? = null
            try {
                val cacheFile = java.io.File(thumbDir(), "${if (isVideo) "v" else "i"}${id}_$px.jpg")
                if (cacheFile.exists()) {
                    val hit = cacheFile.readBytes()
                    main.post { result.success(hit) }
                    return@execute
                }
                val baseUri = if (isVideo) {
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                } else {
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                }
                val uri = Uri.withAppendedPath(baseUri, id.toString())
                bmp = if (Build.VERSION.SDK_INT >= 29) {
                    runCatching { contentResolver.loadThumbnail(uri, Size(px, px), null) }
                        .getOrNull()
                        ?: if (isVideo) retrieverFrame(uri) else decodeSampled(uri, px)
                } else if (isVideo) {
                    val mmr = MediaMetadataRetriever()
                    try {
                        mmr.setDataSource(context, uri)
                        mmr.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    } finally {
                        mmr.release()
                    }
                } else {
                    MediaStore.Images.Thumbnails.getThumbnail(
                        contentResolver, id, MediaStore.Images.Thumbnails.MINI_KIND, null
                    )
                }
                val out = ByteArrayOutputStream()
                val ok = bmp?.compress(Bitmap.CompressFormat.JPEG, 84, out) ?: false
                val bytes = if (ok) out.toByteArray() else null
                if (bytes != null) {
                    try {
                        cacheFile.writeBytes(bytes)
                    } catch (_: Exception) {
                    }
                }
                main.post {
                    if (bytes != null) result.success(bytes) else result.success(null)
                }
            } catch (e: Exception) {
                main.post { result.success(null) }
            } finally {
                bmp?.recycle()
            }
        }
    }
}
