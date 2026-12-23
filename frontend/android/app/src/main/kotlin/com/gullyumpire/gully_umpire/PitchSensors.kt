package com.gullyumpire.gully_umpire

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.hardware.camera2.CameraCharacteristics as Camera
import android.hardware.camera2.CameraManager
import io.flutter.plugin.common.EventChannel

/** Optional calibration data for the camera selected by CameraX. */
class PitchSensors(private val context: Context) : EventChannel.StreamHandler {
    private val sensors = context.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private var listener: SensorEventListener? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stop()
        try {
            val manager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
            val info = manager.getCameraCharacteristics(arguments as String)
            check(info.get(Camera.LENS_FACING) == Camera.LENS_FACING_BACK)
            // Multiple possible focal lengths require per-frame lens selection metadata.
            val focal = requireNotNull(info.get(Camera.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.singleOrNull())
            val size = requireNotNull(info.get(Camera.SENSOR_INFO_PHYSICAL_SIZE))
            val pixels = requireNotNull(info.get(Camera.SENSOR_INFO_PIXEL_ARRAY_SIZE))
            val active = requireNotNull(info.get(Camera.SENSOR_INFO_ACTIVE_ARRAY_SIZE))
            val width = size.width.toDouble() * active.width() / pixels.width
            val height = size.height.toDouble() * active.height() / pixels.height
            val gravity = requireNotNull(sensors.getDefaultSensor(Sensor.TYPE_GRAVITY))
            val current = object : SensorEventListener {
                override fun onAccuracyChanged(sensor: Sensor, accuracy: Int) {}
                override fun onSensorChanged(event: SensorEvent) {
                    if (listener !== this) return
                    val v = event.values
                    events.success(listOf(focal.toDouble(), width, height,
                        v[0].toDouble(), v[1].toDouble(), v[2].toDouble()))
                }
            }
            listener = current
            check(sensors.registerListener(current, gravity, 100_000))
        } catch (_: Exception) {
            stop()
            events.endOfStream()
        }
    }

    override fun onCancel(arguments: Any?) = stop()

    fun stop() {
        listener?.let { sensors.unregisterListener(it) }
        listener = null
    }
}
