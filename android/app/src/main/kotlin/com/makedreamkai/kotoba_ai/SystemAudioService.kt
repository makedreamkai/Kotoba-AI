package com.makedreamkai.kotoba_ai

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.EventChannel
import kotlin.concurrent.thread

private const val RATE = 16000

/** 100 毫秒的 16bit 单声道声音。 */
private const val CHUNK = RATE / 10 * 2

/** 采集其他应用正在播放的声音。系统要求在 mediaProjection 类型的前台服务里进行。 */
@RequiresApi(Build.VERSION_CODES.Q)
class SystemAudioService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private var projection: MediaProjection? = null
    private var record: AudioRecord? = null
    private var reader: Thread? = null

    @Volatile
    private var running = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            startForeground(2, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            @Suppress("DEPRECATION")
            val consent = intent?.getParcelableExtra<Intent>(EXTRA_DATA) ?: error("没有授权信息")
            capture(intent.getIntExtra(EXTRA_CODE, 0), consent)
            report(null)
        } catch (e: Exception) {
            report(e.message ?: "无法采集")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun notification(): Notification {
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, "声音采集中", NotificationManager.IMPORTANCE_LOW),
        )
        return Notification.Builder(this, CHANNEL)
            .setContentTitle("Kotoba-AI 正在转写手机声音")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .build()
    }

    // 录音权限在申请系统授权之前已经确认过
    @SuppressLint("MissingPermission")
    private fun capture(code: Int, consent: Intent) {
        val manager = getSystemService(MediaProjectionManager::class.java)
        val granted = manager.getMediaProjection(code, consent) ?: error("授权已失效")
        projection = granted
        granted.registerCallback(
            object : MediaProjection.Callback() {
                override fun onStop() {
                    if (!running) return
                    // 用户从系统通知里停止了采集
                    sink?.error("stopped", "系统停止了声音采集", null)
                    stopSelf()
                }
            },
            main,
        )
        val config = AudioPlaybackCaptureConfiguration.Builder(granted)
            .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
            .addMatchingUsage(AudioAttributes.USAGE_GAME)
            .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
            .build()
        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setSampleRate(RATE)
            .setChannelMask(AudioFormat.CHANNEL_IN_MONO)
            .build()
        val minimum = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val capture = AudioRecord.Builder()
            .setAudioFormat(format)
            .setBufferSizeInBytes(maxOf(minimum, CHUNK * 4))
            .setAudioPlaybackCaptureConfig(config)
            .build()
        record = capture
        capture.startRecording()
        running = true
        reader = thread(name = "system-audio") {
            val buffer = ByteArray(CHUNK)
            while (running) {
                val count = capture.read(buffer, 0, buffer.size)
                if (count < 0) {
                    main.post { if (running) sink?.error("read", "读取声音失败", null) }
                    break
                }
                if (count == 0) continue
                val chunk = buffer.copyOf(count)
                main.post { if (running) sink?.success(chunk) }
            }
        }
    }

    override fun onDestroy() {
        running = false
        try {
            record?.stop()
        } catch (_: IllegalStateException) {
            // 没有成功开始时无需停止
        }
        reader?.join(500)
        record?.release()
        projection?.stop()
        record = null
        projection = null
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL = "system_audio"
        const val EXTRA_CODE = "code"
        const val EXTRA_DATA = "data"

        var sink: EventChannel.EventSink? = null

        /** 启动结果的回调：成功时参数为 null。 */
        var onStarted: ((String?) -> Unit)? = null

        private fun report(error: String?) {
            onStarted?.invoke(error)
            onStarted = null
        }
    }
}
