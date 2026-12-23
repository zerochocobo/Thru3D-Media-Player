package org.vrpassthroughplayer.plugin

import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest

/** The calibrated passthrough cameras, left first. Stills and video open them differently. */
internal class QuestEyes private constructor(val eyes: List<Eye>, val problem: String) {
    class Eye(val id: String, val info: CameraCharacteristics, val lens: ToolLens, val correction: Int?)

    companion object {
        /** [problem] names what is missing when there are not [count] usable cameras. */
        fun find(context: Context, count: Int): QuestEyes {
            val manager = context.getSystemService(CameraManager::class.java)
            // Filter on both Meta vendor tags. Do not accidentally return the avatar camera.
            val source = CameraCharacteristics.Key("com.meta.extra_metadata.camera_source", Int::class.java)
            val position = CameraCharacteristics.Key("com.meta.extra_metadata.position", Int::class.java)
            val cameras = mutableMapOf<Int, Pair<String, CameraCharacteristics>>()
            for (id in manager.cameraIdList) {
                val info = manager.getCameraCharacteristics(id)
                if (runCatching { info.get(source) }.getOrNull() != 0) continue
                val side = runCatching { info.get(position) }.getOrNull() ?: continue
                cameras[side] = id to info
            }
            val eyes = mutableListOf<Eye>()
            for (index in 0 until count) {
                val (id, info) = cameras[index] ?: return QuestEyes(eyes,"passthrough")
                if (info[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP] == null) return QuestEyes(eyes,"format")
                val sensor = info[CameraCharacteristics.SENSOR_INFO_PRE_CORRECTION_ACTIVE_ARRAY_SIZE]
                    ?: info[CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE] ?: return QuestEyes(eyes,"lens")
                val lens = ToolLens(
                    info[CameraCharacteristics.LENS_INTRINSIC_CALIBRATION] ?: return QuestEyes(eyes,"lens"),
                    info[CameraCharacteristics.LENS_POSE_ROTATION] ?: return QuestEyes(eyes,"pose"),
                    info[CameraCharacteristics.LENS_POSE_TRANSLATION] ?: return QuestEyes(eyes,"pose"),
                    sensor.width(), sensor.height()
                )
                val corrections = info[CameraCharacteristics.DISTORTION_CORRECTION_AVAILABLE_MODES]
                eyes.add(Eye(id,info,lens,listOf(CaptureRequest.DISTORTION_CORRECTION_MODE_FAST,
                    CaptureRequest.DISTORTION_CORRECTION_MODE_HIGH_QUALITY).firstOrNull { corrections?.contains(it) == true }))
            }
            return QuestEyes(eyes,"")
        }
    }
}
