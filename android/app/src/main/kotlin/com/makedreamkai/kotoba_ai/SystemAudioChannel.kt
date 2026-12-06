package com.makedreamkai.kotoba_ai

import android.app.Activity
import android.content.Intent
import android.media.projection.MediaProjectionConfig
import android.media.projection.MediaProjectionManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

private const val REQUEST_CAPTURE = 2002

/** 把系统声音采集接到 Dart：先弹授权框，再启动采集服务。 */
class SystemAudioChannel(private val activity: Activity, messenger: BinaryMessenger) {
    private var authorizing: MethodChannel.Result? = null

    /** 授权只能用一次，每次开始采集前都要重新申请。 */
    private var consent: Pair<Int, Intent>? = null

    init {
        MethodChannel(messenger, "kotoba/system_audio").setMethodCallHandler { call, result ->
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                return@setMethodCallHandler result.error("unsupported", "需要 Android 10 或更高版本", null)
            }
            try {
                when (call.method) {
                    "authorize" -> authorize(result)
                    "start" -> start(result)
                    "stop" -> {
                        activity.stopService(Intent(activity, SystemAudioService::class.java))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("system_audio", e.message, null)
            }
        }
        EventChannel(messenger, "kotoba/system_audio/data").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) SystemAudioService.sink = events
                }

                override fun onCancel(arguments: Any?) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) SystemAudioService.sink = null
                }
            },
        )
    }

    private fun authorize(result: MethodChannel.Result) {
        if (authorizing != null) return result.success(false)
        val manager = activity.getSystemService(MediaProjectionManager::class.java)
        val request = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // 采集整个屏幕的声音，而不是让用户挑单个应用
            manager.createScreenCaptureIntent(MediaProjectionConfig.createConfigForDefaultDisplay())
        } else {
            manager.createScreenCaptureIntent()
        }
        authorizing = result
        activity.startActivityForResult(request, REQUEST_CAPTURE)
    }

    private fun start(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val (code, data) = consent ?: return result.error("system_audio", "还没有授权", null)
        consent = null
        SystemAudioService.onStarted = { error ->
            if (error == null) result.success(null) else result.error("system_audio", error, null)
        }
        activity.startForegroundService(
            Intent(activity, SystemAudioService::class.java)
                .putExtra(SystemAudioService.EXTRA_CODE, code)
                .putExtra(SystemAudioService.EXTRA_DATA, data),
        )
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST_CAPTURE) return
        val granted = resultCode == Activity.RESULT_OK && data != null
        consent = if (granted) resultCode to data!! else null
        authorizing?.success(granted)
        authorizing = null
    }

    fun dispose() {
        activity.stopService(Intent(activity, SystemAudioService::class.java))
    }
}
