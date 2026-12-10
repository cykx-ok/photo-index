package com.photoindex.photo_index_app

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.Log
import java.io.File
import java.nio.FloatBuffer
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 与 macOS 版 PhotoCore 完全同源的人脸引擎：
 *   - 检测：YuNet（同一个 yunet.onnx，640×640，BGR 0–255）
 *   - 特征：w600k_r50（ArcFace R50，512 维，RGB、(x-127.5)/127.5，L2 归一化）
 *   - 对齐：五点 Umeyama 相似变换到 112×112，双线性采样，越界钳制
 * 常量、公式、阈值逐行照抄 face.cpp，保证「平移」而不是「重写」。
 */
class FaceEngine(private val ctx: Context) {

    companion object {
        const val DIM = 512
        const val kDet = 640
        const val kAlign = 112
        const val kDim = DIM

        // SFace 参考点，顺序与 YuNet 输出一致（右眼、左眼、鼻尖、右嘴角、左嘴角）
        private val kRef = arrayOf(
            floatArrayOf(38.2946f, 51.6963f),
            floatArrayOf(73.5318f, 51.5014f),
            floatArrayOf(56.0252f, 71.7366f),
            floatArrayOf(41.5493f, 92.3655f),
            floatArrayOf(70.7299f, 92.2041f)
        )
        private const val kRefMeanX = 56.0262f
        private const val kRefMeanY = 71.9008f
        const val SCORE_THRESH = 0.6f
        const val MIN_FACE_RATIO = 0.022f
        const val NMS_IOU = 0.3f
    }

    private var env: OrtEnvironment? = null
    private var det: OrtSession? = null
    private var rec: OrtSession? = null
    private var detOutNames: List<String> = emptyList()
    private var detIn = "input"
    private var recIn = "input"
    var error: String? = null
    var detPath: String? = null
    var recPath: String? = null
    var arcface = true

    val ready: Boolean get() = det != null && rec != null

    /** 模型搜索顺序：内部 files/models → 外部 files/models → 资产 yunet（检测部分） */
    private fun candidates(name: String): List<File> {
        val list = ArrayList<File>()
        list.add(File(File(ctx.filesDir, "models"), name))
        ctx.getExternalFilesDir("models")?.let { list.add(File(it, name)) }
        return list
    }

    fun load(): String? {
        if (ready) return null
        try {
            val e = OrtEnvironment.getEnvironment()
            env = e
            val opts = OrtSession.SessionOptions().apply {
                setIntraOpNumThreads(2)
                setInterOpNumThreads(1)
                setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            }

            // ---- 检测模型：资产里就有一份，先落地到 files 再加载 ----
            var detFile = candidates("yunet.onnx").firstOrNull { it.exists() }
            if (detFile == null) {
                val out = File(File(ctx.filesDir, "models"), "yunet.onnx")
                out.parentFile?.mkdirs()
                ctx.assets.open("models/yunet.onnx").use { ins ->
                    out.outputStream().use { ins.copyTo(it) }
                }
                detFile = out
            }
            detPath = detFile.absolutePath

            // ---- 特征模型：优先用户放的（可以换成别的权重），没有再解包 APK 内置那份 ----
            var recFile = candidates("w600k_r50.onnx").firstOrNull { it.exists() }
            if (recFile == null) {
                val out = File(File(ctx.filesDir, "models"), "w600k_r50.onnx")
                out.parentFile?.mkdirs()
                val packaged = runCatching {
                    ctx.assets.open("models/w600k_r50.onnx").use { ins ->
                        out.outputStream().use { ins.copyTo(it) }
                    }
                    out.exists() && out.length() > 1024
                }.getOrDefault(false)
                if (packaged) recFile = out
            }
            if (recFile == null) {
                recFile = candidates("sface.onnx").firstOrNull { it.exists() }
                arcface = false
            }
            if (recFile == null) {
                error = "缺特征模型：安装包内置那份没解出来，可手动把 w600k_r50.onnx 放到 " +
                    File(File(ctx.filesDir, "models"), "w600k_r50.onnx").absolutePath
                return error
            }
            recPath = recFile.absolutePath
            arcface = recFile.name.startsWith("w600k")

            det = e.createSession(detFile.absolutePath, opts)
            rec = e.createSession(recFile.absolutePath, opts)
            detIn = det!!.inputNames.first()
            detOutNames = det!!.outputNames.toList()
            recIn = rec!!.inputNames.first()
            error = null
            return null
        } catch (t: Throwable) {
            error = "${t.javaClass.simpleName}: ${t.message}"
            det = null
            rec = null
            return error
        }
    }

    private fun statusMap(): Map<String, Any> = mapOf(
        "ready" to ready,
        "dim" to if (arcface) DIM else 128,
        "arcface" to arcface,
        "det" to (detPath ?: ""),
        "rec" to (recPath ?: ""),
        "error" to (error ?: "")
    )

    fun status(): Map<String, Any> {
        if (!ready) load()
        return statusMap()
    }

    /** 对一张图：检测所有人脸 → 逐张对齐取 512 维特征 */
    fun scan(uri: Uri): List<Map<String, Any>> {
        if (load() != null) throw IllegalStateException(error)
        val bmp = decode(uri) ?: throw IllegalStateException("decode failed")
        try {
            val faces = detect(bmp)
            // 每张照片打一条会刷满 logcat，只在 Debug 包里留
            if (BuildConfig.DEBUG) {
                Log.i("FaceEngine", "scan ${bmp.width}x${bmp.height} -> ${faces.size} faces")
            }
            val out = ArrayList<Map<String, Any>>(faces.size)
            for (f in faces) {
                val v = embed(bmp, f) ?: continue
                val m = HashMap<String, Any>()
                m["x"] = f.x / bmp.width
                m["y"] = f.y / bmp.height
                m["w"] = f.w / bmp.width
                m["h"] = f.h / bmp.height
                m["score"] = f.score
                m["px"] = f.w * f.h // 人脸像素面积，用来挑封面/种子
                val arr = DoubleArray(v.size)
                for (i in v.indices) arr[i] = v[i].toDouble()
                m["vec"] = arr
                out.add(m)
            }
            return out
        } finally {
            bmp.recycle()
        }
    }

    private fun decode(uri: Uri): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        ctx.contentResolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, bounds)
        }
        var sample = 1
        val longest = max(bounds.outWidth, bounds.outHeight)
        // 尽量按原分辨率解码，保证和 Mac 一样只有一次缩放；超大图才降采样防 OOM
        while (longest / (sample * 2) >= 4500) sample *= 2
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        return ctx.contentResolver.openInputStream(uri)?.use {
            BitmapFactory.decodeStream(it, null, opts)
        }
    }

    private class FaceBox(
        var x: Float,
        var y: Float,
        var w: Float,
        var h: Float,
        var score: Float,
        val kps: FloatArray
    )

    private fun detect(src: Bitmap): List<FaceBox> {
        // 缩到 640 之前先逐次对半缩（等价面积平均），避免一次大比例双线性带来的走样，
        // 让检测输入尽量贴近 Mac 端 vImage 的缩放结果
        var pre = src
        var pw = src.width
        var ph = src.height
        while (pw >= kDet * 2 && ph >= kDet * 2 && pw > 1 && ph > 1) {
            val nw = (pw + 1) / 2
            val nh = (ph + 1) / 2
            val nb = Bitmap.createScaledBitmap(pre, nw, nh, true)
            if (pre !== src) pre.recycle()
            pre = nb
            pw = nw
            ph = nh
        }
        val scaled = Bitmap.createScaledBitmap(pre, kDet, kDet, true)
        val px = IntArray(kDet * kDet)
        scaled.getPixels(px, 0, kDet, 0, 0, kDet, kDet)
        if (scaled !== pre) scaled.recycle()
        if (pre !== src) pre.recycle()

        // YuNet 要 BGR、0–255、CHW，不做均值归一化
        val blob = FloatArray(3 * kDet * kDet)
        val n = kDet * kDet
        for (i in 0 until n) {
            val c = px[i]
            val r = ((c shr 16) and 0xFF).toFloat()
            val g = ((c shr 8) and 0xFF).toFloat()
            val b = (c and 0xFF).toFloat()
            blob[i] = b
            blob[n + i] = g
            blob[2 * n + i] = r
        }

        val tensor = OnnxTensor.createTensor(
            env, FloatBuffer.wrap(blob), longArrayOf(1, 3, kDet.toLong(), kDet.toLong())
        )
        val res = det!!.run(mapOf(detIn to tensor))
        val out = ArrayList<FaceBox>()
        try {
            val byName = HashMap<String, java.nio.FloatBuffer>()
            for (name in detOutNames) {
                val t = res.get(name).orElse(null) as? OnnxTensor ?: continue
                byName[name] = t.floatBuffer
            }
            val strides = intArrayOf(8, 16, 32)
            for (stride in strides) {
                val cls = byName["cls_$stride"] ?: continue
                val obj = byName["obj_$stride"] ?: continue
                val bbox = byName["bbox_$stride"] ?: continue
                val kps = byName["kps_$stride"] ?: continue
                val cols = kDet / stride
                val rows = kDet / stride
                for (r in 0 until rows) {
                    for (c in 0 until cols) {
                        val idx = r * cols + c
                        val score = sqrt(
                            clamp01(cls.get(idx)) * clamp01(obj.get(idx))
                        )
                        if (score < SCORE_THRESH) continue
                        val cx = (c + bbox.get(idx * 4)) * stride
                        val cy = (r + bbox.get(idx * 4 + 1)) * stride
                        val w = exp(bbox.get(idx * 4 + 2)) * stride
                        val h = exp(bbox.get(idx * 4 + 3)) * stride
                        val kp = FloatArray(10)
                        for (k in 0 until 5) {
                            kp[k * 2] = (kps.get(idx * 10 + k * 2) + c) * stride
                            kp[k * 2 + 1] = (kps.get(idx * 10 + k * 2 + 1) + r) * stride
                        }
                        out.add(FaceBox(cx - w / 2f, cy - h / 2f, w, h, score, kp))
                    }
                }
            }
        } finally {
            res.close()
            tensor.close()
        }
        if (out.isEmpty()) return out

        out.sortByDescending { it.score }
        val kept = ArrayList<FaceBox>()
        for (f in out) {
            if (f.w < kDet * MIN_FACE_RATIO || f.h < kDet * MIN_FACE_RATIO) continue
            var drop = false
            for (k in kept) {
                if (iou(f, k) > NMS_IOU) {
                    drop = true
                    break
                }
            }
            if (!drop) kept.add(f)
        }
        val sx = src.width.toFloat() / kDet
        val sy = src.height.toFloat() / kDet
        for (f in kept) {
            f.x *= sx
            f.y *= sy
            f.w *= sx
            f.h *= sy
            for (k in 0 until 5) {
                f.kps[k * 2] *= sx
                f.kps[k * 2 + 1] *= sy
            }
        }
        return kept
    }

    private fun clamp01(v: Float) = if (v < 0f) 0f else if (v > 1f) 1f else v

    private fun iou(a: FaceBox, b: FaceBox): Float {
        val x1 = max(a.x, b.x)
        val y1 = max(a.y, b.y)
        val x2 = min(a.x + a.w, b.x + b.w)
        val y2 = min(a.y + a.h, b.y + b.h)
        val iw = x2 - x1
        val ih = y2 - y1
        if (iw <= 0 || ih <= 0) return 0f
        val inter = iw * ih
        return inter / (a.w * a.h + b.w * b.h - inter + 1e-9f)
    }

    private fun embed(bmp: Bitmap, face: FaceBox): FloatArray? {
        // ---- 1. 五点相似变换（Umeyama 的二维闭式解）----
        var mx = 0.0
        var my = 0.0
        for (i in 0 until 5) {
            mx += face.kps[i * 2]
            my += face.kps[i * 2 + 1]
        }
        mx /= 5.0
        my /= 5.0

        var a = 0.0
        var b = 0.0
        var va = 0.0
        for (i in 0 until 5) {
            val sx = face.kps[i * 2] - mx
            val sy = face.kps[i * 2 + 1] - my
            val dx = (kRef[i][0] - kRefMeanX).toDouble()
            val dy = (kRef[i][1] - kRefMeanY).toDouble()
            a += sx * dy - sy * dx
            b += sx * dx + sy * dy
            va += sx * sx + sy * sy
        }
        if (va < 1e-6) return null
        val theta = atan2(a, b)
        val scale = sqrt(a * a + b * b) / va
        if (!(scale > 1e-6)) return null
        val c = cos(theta)
        val s = sin(theta)

        // ---- 2. 采样成 112×112，RGB，ArcFace 口径 ----
        val w = bmp.width
        val h = bmp.height
        val pixels = IntArray(w * h)
        bmp.getPixels(pixels, 0, w, 0, 0, w, h)
        val plane = kAlign * kAlign
        val data = FloatArray(3 * plane)
        for (v in 0 until kAlign) {
            for (u in 0 until kAlign) {
                val dx = u - kRefMeanX
                val dy = v - kRefMeanY
                val sx = (c * dx + s * dy) / scale + mx
                val sy = (-s * dx + c * dy) / scale + my
                val col = bilinearIndex(pixels, w, h, sx, sy)
                val r = ((col shr 16) and 0xFF).toFloat()
                val g = ((col shr 8) and 0xFF).toFloat()
                val bl = (col and 0xFF).toFloat()
                val o = v * kAlign + u
                if (arcface) {
                    data[o] = (r - 127.5f) / 127.5f
                    data[plane + o] = (g - 127.5f) / 127.5f
                    data[2 * plane + o] = (bl - 127.5f) / 127.5f
                } else {
                    data[o] = r
                    data[plane + o] = g
                    data[2 * plane + o] = bl
                }
            }
        }

        // ---- 3. 推理 + L2 归一化 ----
        val tensor = OnnxTensor.createTensor(
            env, FloatBuffer.wrap(data),
            longArrayOf(1, 3, kAlign.toLong(), kAlign.toLong())
        )
        val res = rec!!.run(mapOf(recIn to tensor))
        try {
            val name = rec!!.outputNames.first()
            val t = res.get(name).orElse(null) as? OnnxTensor ?: return null
            val fb = t.floatBuffer
            val dim = fb.remaining()
            if (dim != DIM && dim != 128) return null
            val v = FloatArray(dim)
            fb.get(v)
            var norm = 0f
            for (x in v) norm += x * x
            norm = sqrt(norm)
            if (norm < 1e-9f) return null
            for (i in v.indices) v[i] /= norm
            return v
        } finally {
            res.close()
            tensor.close()
        }
    }

    /** 双线性采样（ARGB int 数组），越界按边缘钳制，返回最近像素下标 */
    private fun bilinearIndex(px: IntArray, w: Int, h: Int, fx: Double, fy: Double): Int {
        val x = min(max(fx, 0.0), (w - 1).toDouble())
        val y = min(max(fy, 0.0), (h - 1).toDouble())
        val x0 = x.toInt()
        val y0 = y.toInt()
        val x1 = min(x0 + 1, w - 1)
        val y1 = min(y0 + 1, h - 1)
        val tx = x - x0
        val ty = y - y0
        val c00 = px[y0 * w + x0]
        val c10 = px[y0 * w + x1]
        val c01 = px[y1 * w + x0]
        val c11 = px[y1 * w + x1]
        fun ch(c: Int, sh: Int) = ((c shr sh) and 0xFF).toDouble()
        val w00 = (1 - tx) * (1 - ty)
        val w10 = tx * (1 - ty)
        val w01 = (1 - tx) * ty
        val w11 = tx * ty
        val r = (ch(c00, 16) * w00 + ch(c10, 16) * w10 + ch(c01, 16) * w01 + ch(c11, 16) * w11).toInt()
        val g = (ch(c00, 8) * w00 + ch(c10, 8) * w10 + ch(c01, 8) * w01 + ch(c11, 8) * w11).toInt()
        val b = (ch(c00, 0) * w00 + ch(c10, 0) * w10 + ch(c01, 0) * w01 + ch(c11, 0) * w11).toInt()
        return (r shl 16) or (g shl 8) or b  // 只要 RGB，alpha 不用管
    }

    fun close() {
        try {
            det?.close()
        } catch (_: Throwable) {
        }
        try {
            rec?.close()
        } catch (_: Throwable) {
        }
        det = null
        rec = null
    }
}
