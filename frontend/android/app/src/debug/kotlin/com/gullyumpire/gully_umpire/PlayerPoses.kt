package com.gullyumpire.gully_umpire

import android.content.Context
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.poselandmarker.PoseLandmarker
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Run the multi-person model on a tight NV21 wicket crop off the UI thread. */
class PlayerPoses(private val context: Context) : MethodChannel.MethodCallHandler, AutoCloseable {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var model: PoseLandmarker? = null
    private var closed = false

    private fun detector(): PoseLandmarker {
        model?.let { return it }
        val options = PoseLandmarker.PoseLandmarkerOptions.builder()
            .setBaseOptions(BaseOptions.builder()
                .setModelAssetPath("pose_landmarker_full.task").build())
            .setNumPoses(3)
            .setMinPoseDetectionConfidence(0.55f)
            .setMinPosePresenceConfidence(0.55f)
            .build()
        return PoseLandmarker.createFromOptions(context, options).also { model = it }
    }

    private fun detect(call: MethodCall): List<DoubleArray> {
        val bytes = requireNotNull(call.argument<ByteArray>("nv21"))
        val w = requireNotNull(call.argument<Int>("w"))
        val h = requireNotNull(call.argument<Int>("h"))
        val turn = requireNotNull(call.argument<Int>("turn"))
        require(w in 16..4096 && h in 16..4096 && w % 2 == 0 && h % 2 == 0 &&
            bytes.size == w*h*3/2 && turn in 0..270 && turn % 90 == 0)
        val width = if (turn % 180 == 0) w else h
        val height = if (turn % 180 == 0) h else w
        val pixels = IntArray(w*h)
        for (y in 0 until h) {
            for (x in 0 until w) {
                val index = y*w+x
                val uv = w*h + y/2*w + (x and -2)
                val cr = (bytes[uv].toInt() and 255) - 128
                val cb = (bytes[uv+1].toInt() and 255) - 128
                val lum = 298*((bytes[index].toInt() and 255) - 16) + 128
                val red = ((lum + 409*cr) shr 8).coerceIn(0,255)
                val green = ((lum - 100*cb - 208*cr) shr 8).coerceIn(0,255)
                val blue = ((lum + 516*cb) shr 8).coerceIn(0,255)
                val dst = when (turn) {
                    90 -> x*h + h-1-y
                    180 -> w*h-1-index
                    270 -> (w-1-x)*h + y
                    else -> index
                }
                pixels[dst] = (255 shl 24) or (red shl 16) or (green shl 8) or blue
            }
        }
        val bitmap = Bitmap.createBitmap(pixels, width, height, Bitmap.Config.ARGB_8888)
        val image = BitmapImageBuilder(bitmap).build()
        try {
            return detector().detect(image).landmarks().map { landmarks ->
                val values = DoubleArray(landmarks.size*3)
                landmarks.forEachIndexed { index, point ->
                    values[index*3] = point.x().toDouble()*width
                    values[index*3+1] = point.y().toDouble()*height
                    values[index*3+2] = minOf(point.visibility().orElse(0f),
                        point.presence().orElse(1f)).toDouble()
                }
                values
            }
        } finally {
            image.close()
            bitmap.recycle()
        }
    }

    private fun release() {
        val previous = model
        model = null
        runCatching { previous?.close() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (closed) return result.error("closed","Pose detector closed",null)
        if (call.method != "poses" && call.method != "release") return result.notImplemented()
        worker.execute {
            try {
                val output = if (call.method == "release") { release(); null } else detect(call)
                main.post { if (!closed) result.success(output) }
            } catch (e: Throwable) {
                release()
                main.post { if (!closed) result.error("pose","Pose detector unavailable",e.javaClass.simpleName) }
            }
        }
    }

    override fun close() {
        if (closed) return
        closed = true
        worker.execute { release() }
        worker.shutdown()
    }
}
