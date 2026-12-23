package com.gullyumpire.gully_umpire

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var players: AutoCloseable? = null
    private val ballChannel by lazy { BallChannel(assets) }
    private val clipReview by lazy { ClipReview(this) }
    private val pitchSensors by lazy { PitchSensors(this) }

    companion object {
        private const val MIC_CONTROL_CHANNEL = "com.gullyumpire.gully_umpire/mic_control"
        private const val MIC_STREAM_CHANNEL = "com.gullyumpire.gully_umpire/mic_stream"
        private const val REQ_RECORD_AUDIO = 4102
        private const val SAMPLE_RATE_HZ = 44100
        private const val CHUNK_BYTES = 4096 // 2048 16-bit mono samples (~46ms)
    }

    private var pendingPermissionResult: MethodChannel.Result? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val recording = AtomicBoolean(false)
    private var audioRecord: AudioRecord? = null
    private var recordThread: Thread? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // The optional detector only ships in local debug builds.
        val handler = runCatching {
            Class.forName("com.gullyumpire.gully_umpire.PlayerPoses")
                .getConstructor(android.content.Context::class.java)
                .newInstance(applicationContext) as MethodChannel.MethodCallHandler
        }.getOrNull()
        if (handler != null) {
            players = handler as AutoCloseable
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.gullyumpire.gully_umpire/poses")
                .setMethodCallHandler(handler)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.gullyumpire.gully_umpire/ball")
            .setMethodCallHandler(ballChannel)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.gullyumpire.gully_umpire/review")
            .setMethodCallHandler(clipReview)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.gullyumpire.gully_umpire/pitch")
            .setStreamHandler(pitchSensors)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MIC_CONTROL_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermission" -> handlePermissionRequest(result)
                    "stop" -> {
                        stopAudioCapture()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, MIC_STREAM_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    if (events == null) return
                    startAudioCapture(events)
                }

                override fun onCancel(arguments: Any?) {
                    stopAudioCapture()
                }
            })
    }

    private fun handlePermissionRequest(result: MethodChannel.Result) {
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            result.success(true)
            return
        }
        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.RECORD_AUDIO),
            REQ_RECORD_AUDIO
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RECORD_AUDIO) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    private fun startAudioCapture(events: EventChannel.EventSink) {
        stopAudioCapture()
        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.RECORD_AUDIO
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        val minBuf = AudioRecord.getMinBufferSize(
            SAMPLE_RATE_HZ,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        )
        if (minBuf <= 0) return

        val bufferSize = maxOf(minBuf * 2, CHUNK_BYTES * 2)
        val recorder = try {
            AudioRecord(
                MediaRecorder.AudioSource.MIC,
                SAMPLE_RATE_HZ,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferSize
            )
        } catch (_: SecurityException) {
            return
        }
        if (recorder.state != AudioRecord.STATE_INITIALIZED) {
            recorder.release()
            return
        }

        audioRecord = recorder
        recording.set(true)
        recorder.startRecording()

        recordThread = thread(start = true, name = "gully-umpire-mic") {
            val buffer = ByteArray(CHUNK_BYTES)
            while (recording.get()) {
                val read = recorder.read(buffer, 0, buffer.size)
                if (read > 1) {
                    // Ensure even byte length for 16-bit PCM frames
                    val evenLen = read and 1.inv()
                    if (evenLen > 0) {
                        val copy = buffer.copyOf(evenLen)
                        mainHandler.post {
                            if (recording.get()) {
                                events.success(copy)
                            }
                        }
                    }
                }
            }
        }
    }

    private fun stopAudioCapture() {
        recording.set(false)
        try {
            recordThread?.join(200)
        } catch (_: InterruptedException) {
            // Best-effort thread shutdown
        }
        recordThread = null
        val recorder = audioRecord
        audioRecord = null
        if (recorder != null) {
            try {
                recorder.stop()
            } catch (_: IllegalStateException) {
                // Already stopped
            }
            recorder.release()
        }
    }

    @Deprecated("Required for the document picker on FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (!clipReview.handle(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onDestroy() {
        players?.close()
        ballChannel.close()
        clipReview.close()
        stopAudioCapture()
        pitchSensors.stop()
        super.onDestroy()
    }
}
