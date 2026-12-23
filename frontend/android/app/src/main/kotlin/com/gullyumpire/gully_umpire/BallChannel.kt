package com.gullyumpire.gully_umpire

import android.content.res.AssetManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Serialized inference. The runtime and weights are only in local debug builds. */
class BallChannel(private val assets: AssetManager) : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var model: BallEngine? = null
    private var closed = false

    private fun engine(): BallEngine {
        model?.let { return it }
        val type = Class.forName("com.gullyumpire.gully_umpire.CricketDetector")
        val bytes = assets.open("ball-local.onnx").use { it.readBytes() }
        val detector = type.getConstructor(ByteArray::class.java).newInstance(bytes) as BallEngine
        model = detector
        return detector
    }

    private fun release() {
        val old = model
        model = null
        runCatching { old?.close() }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (closed) return result.error("closed", "Detector closed", null)
        if (call.method != "detect" && call.method != "release") return result.notImplemented()
        worker.execute {
            try {
                val output = if (call.method == "release") {
                    release()
                    null
                } else {
                    engine().detect(call.argument<ByteArray>("pixels")!!,
                        call.argument<Int>("width")!!, call.argument<Int>("height")!!,
                        call.argument<Int>("stride")!!, call.argument<Int>("rotation")!!,
                        call.argument<Boolean>("color")!!)
                }
                main.post { if (!closed) result.success(output) }
            } catch (e: Throwable) {
                release()
                main.post {
                    if (!closed) result.error("inference", "Ball detector unavailable", e.javaClass.simpleName)
                }
            }
        }
    }

    fun close() {
        if (closed) return
        closed = true
        worker.execute { release() }
        worker.shutdown()
    }
}
