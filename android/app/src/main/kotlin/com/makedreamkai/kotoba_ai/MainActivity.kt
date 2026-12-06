package com.makedreamkai.kotoba_ai

import android.Manifest
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var recording = false
    private var systemAudio: SystemAudioChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        systemAudio = SystemAudioChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kotoba/background").apply {
            setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "start" -> startRecordingService()
                        "stop" -> stopRecordingService()
                        "enterPip" -> enterPip()
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    result.success(null)
                } catch (e: Exception) {
                    result.error("background", e.message, null)
                }
            }
        }
    }

    private fun startRecordingService() {
        // 没有通知权限也能录音，只是看不到“正在录音”的通知
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 2001)
        }
        val service = Intent(this, RecordingService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(service) else startService(service)
        recording = true
        updatePipParams()
    }

    private fun stopRecordingService() {
        stopService(Intent(this, RecordingService::class.java))
        recording = false
        updatePipParams()
    }

    private val supportsPip: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun pipParams(): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9))
        // Android 12 起：录音时离开 App 自动缩成悬浮窗
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) builder.setAutoEnterEnabled(recording)
        return builder.build()
    }

    private fun updatePipParams() {
        if (supportsPip) setPictureInPictureParams(pipParams())
    }

    private fun enterPip() {
        if (supportsPip) enterPictureInPictureMode(pipParams())
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (recording && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) enterPip()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        channel?.invokeMethod("pip", isInPictureInPictureMode)
    }

    @Deprecated("FlutterActivity 只提供这个回调")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        systemAudio?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        systemAudio?.dispose()
        if (recording) stopService(Intent(this, RecordingService::class.java))
        super.onDestroy()
    }
}
