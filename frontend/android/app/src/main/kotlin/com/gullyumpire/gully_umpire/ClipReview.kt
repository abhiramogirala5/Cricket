package com.gullyumpire.gully_umpire

import android.app.Activity
import android.content.Intent
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.SystemClock
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.DataOutputStream
import java.io.File
import kotlin.concurrent.thread

/** Short, user-selected video segment. Only luma and presentation times leave the decoder. */
class ClipReview(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var pending: MethodChannel.Result? = null
    private var startUs = 0L
    @Volatile private var closed = false
    private val request = 4619

    @Suppress("DEPRECATION")
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "pick") return result.notImplemented()
        if (pending != null || closed) return result.error("busy", "Picker unavailable", null)
        startUs = (call.argument<Number>("startMs")?.toLong() ?: 0L).coerceIn(0L, 86400000L) * 1000L
        pending = result
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "video/*"
                putExtra(Intent.EXTRA_LOCAL_ONLY, true)
            }
            activity.startActivityForResult(intent, request)
        } catch (_: Exception) {
            pending = null
            result.error("picker", "Cannot open videos", null)
        }
    }

    fun handle(code: Int, outcome: Int, data: Intent?): Boolean {
        if (code != request) return false
        val callback = pending ?: return true
        val uri = data?.data
        if (outcome != Activity.RESULT_OK || uri == null || uri.scheme != "content") {
            pending = null
            callback.success(null)
            return true
        }
        thread(name = "delivery-clip") {
            val file = runCatching { readClip(uri) }.getOrNull()
            activity.runOnUiThread {
                pending = null
                if (closed) file?.delete()
                else if (file != null) callback.success(file.absolutePath)
                else callback.error("decode", "No decodable frames in this interval", null)
            }
        }
        return true
    }

    fun close() {
        closed = true
        pending = null
    }

    private fun readClip(uri: Uri): File {
        val extractor = MediaExtractor()
        var keep = false
        val file = File.createTempFile("delivery-", ".luma", activity.cacheDir)
        try {
            extractor.setDataSource(activity, uri, null)
            val track = (0 until extractor.trackCount).first {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
            }
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val rotation = if (format.containsKey(MediaFormat.KEY_ROTATION))
                format.getInteger(MediaFormat.KEY_ROTATION) else 0
            format.setInteger(MediaFormat.KEY_ROTATION, 0)
            format.setInteger(MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
            if (startUs > 0) extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val decoder = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            try {
                decoder.configure(format, null, null, 0)
                decoder.start()
                DataOutputStream(file.outputStream().buffered()).use { out ->
                    out.writeInt(rotation)
                    decode(extractor, decoder, out)
                }
            } finally {
                decoder.release()
            }
            keep = true
            return file
        } finally {
            extractor.release()
            if (!keep) file.delete()
        }
    }

    private fun decode(extractor: MediaExtractor, decoder: MediaCodec, out: DataOutputStream) {
        val info = MediaCodec.BufferInfo()
        val deadline = SystemClock.elapsedRealtime() + 30000
        val eos = MediaCodec.BUFFER_FLAG_END_OF_STREAM
        var ended = false
        var last = -1L
        var count = 0
        while (!closed && count < 180 && out.size() < 28 * 1024 * 1024) {
            check(SystemClock.elapsedRealtime() < deadline)
            if (!ended) {
                val index = decoder.dequeueInputBuffer(5000)
                if (index >= 0) {
                    val input = decoder.getInputBuffer(index)!!
                    input.clear()
                    val size = extractor.readSampleData(input, 0)
                    if (size < 0) {
                        decoder.queueInputBuffer(index, 0, 0, 0, eos)
                        ended = true
                    } else {
                        decoder.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val index = decoder.dequeueOutputBuffer(info, 5000)
            if (index < 0) continue
            try {
                val elapsed = info.presentationTimeUs - startUs
                if (elapsed >= 4000000) break
                if (elapsed >= 0 && info.size > 0 && elapsed / 1000 > last &&
                    info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                    decoder.getOutputImage(index)!!.use { image ->
                        last = elapsed / 1000
                        writeFrame(out, last.toInt(), image)
                        count++
                    }
                }
                if (info.flags and eos != 0) break
            } finally {
                decoder.releaseOutputBuffer(index, false)
            }
        }
        check(count >= 2 && !closed)
    }

    private fun writeFrame(out: DataOutputStream, time: Int, image: Image) {
        val crop = image.cropRect
        val step = (maxOf(crop.width(), crop.height()) + 639) / 640
        val w = crop.width() / step
        val h = crop.height() / step
        require(w >= 8 && h >= 8)
        val plane = image.planes[0]
        val buffer = plane.buffer
        val stride = plane.rowStride
        val pixel = plane.pixelStride
        val start = buffer.position() + crop.top * stride + crop.left * pixel
        val line = ByteArray(w)
        out.writeInt(time)
        out.writeInt(w)
        out.writeInt(h)
        for (y in 0 until h) {
            val row = start + (y * step + step / 2) * stride
            if (step == 1 && pixel == 1) {
                buffer.position(row)
                buffer.get(line)
            } else {
                for (x in 0 until w) line[x] = buffer.get(row + (x * step + step / 2) * pixel)
            }
            out.write(line)
        }
    }
}
