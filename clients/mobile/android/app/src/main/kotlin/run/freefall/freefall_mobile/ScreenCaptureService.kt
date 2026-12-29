package run.freefall.freefall_mobile

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.util.DisplayMetrics
import android.view.WindowManager
import java.io.ByteArrayOutputStream

/**
 * Foreground MediaProjection service with persistent recording indicator, Stop action,
 * and background-thread JPEG encoding throttled to the configured FPS.
 */
class ScreenCaptureService : Service() {
    private var projection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var imageReader: ImageReader? = null
    private var workerThread: HandlerThread? = null
    private var workerHandler: Handler? = null

    private var lastFrameMs: Long = 0L
    private var minIntervalMs: Long = 1000L
    private var jpegQuality: Int = 65

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopCapture()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START -> {
                val resultCode = intent.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED)
                val data = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(EXTRA_DATA, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(EXTRA_DATA)
                }
                if (resultCode != Activity.RESULT_OK || data == null) {
                    stopSelf()
                    return START_NOT_STICKY
                }
                val fps = intent.getDoubleExtra(EXTRA_FPS, 1.0).coerceIn(0.25, 3.0)
                val maxWidth = intent.getIntExtra(EXTRA_MAX_WIDTH, 1080).coerceIn(480, 1920)
                jpegQuality = intent.getIntExtra(EXTRA_JPEG_QUALITY, 65).coerceIn(30, 90)
                minIntervalMs = (1000.0 / fps).toLong().coerceAtLeast(250L)

                startForegroundWithNotification()
                startCapture(resultCode, data, maxWidth)
            }
        }
        return START_NOT_STICKY
    }

    private fun startForegroundWithNotification() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Freefall Screen Sharing",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Shown while your screen is actively shared with a Freefall engine."
        }
        manager.createNotificationChannel(channel)

        val stopIntent = Intent(this, ScreenCaptureService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPending = PendingIntent.getService(
            this,
            1001,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("Freefall is sharing your screen")
            .setContentText("Tap Stop to end screen capture immediately.")
            .setSmallIcon(android.R.drawable.ic_menu_view)
            .setOngoing(true)
            .addAction(
                Notification.Action.Builder(
                    null,
                    "Stop",
                    stopPending,
                ).build(),
            )
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun startCapture(resultCode: Int, data: Intent, maxWidth: Int) {
        stopCapture()
        val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val mp = mgr.getMediaProjection(resultCode, data) ?: return
        projection = mp
        mp.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() {
                stopCapture()
                stopSelf()
            }
        }, null)

        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        val metrics = DisplayMetrics()
        @Suppress("DEPRECATION")
        wm.defaultDisplay.getRealMetrics(metrics)

        val srcW = metrics.widthPixels.coerceAtLeast(1)
        val srcH = metrics.heightPixels.coerceAtLeast(1)
        val scale = if (srcW > maxWidth) maxWidth.toFloat() / srcW.toFloat() else 1f
        val dstW = (srcW * scale).toInt().coerceAtLeast(1)
        val dstH = (srcH * scale).toInt().coerceAtLeast(1)

        val thread = HandlerThread("freefall-screen-capture").apply { start() }
        val handler = Handler(thread.looper)
        workerThread = thread
        workerHandler = handler

        val reader = ImageReader.newInstance(dstW, dstH, PixelFormat.RGBA_8888, 2)
        imageReader = reader
        reader.setOnImageAvailableListener({ ir ->
            val now = System.currentTimeMillis()
            val image = ir.acquireLatestImage() ?: return@setOnImageAvailableListener
            try {
                if (now - lastFrameMs < minIntervalMs) {
                    return@setOnImageAvailableListener
                }
                lastFrameMs = now
                val plane = image.planes[0]
                val buffer = plane.buffer
                val pixelStride = plane.pixelStride
                val rowStride = plane.rowStride
                val rowPadding = rowStride - pixelStride * dstW
                val paddedBitmap = Bitmap.createBitmap(
                    dstW + rowPadding / pixelStride,
                    dstH,
                    Bitmap.Config.ARGB_8888,
                )
                paddedBitmap.copyPixelsFromBuffer(buffer)
                val cropped = if (paddedBitmap.width != dstW) {
                    Bitmap.createBitmap(paddedBitmap, 0, 0, dstW, dstH).also {
                        paddedBitmap.recycle()
                    }
                } else {
                    paddedBitmap
                }
                val stream = ByteArrayOutputStream()
                cropped.compress(Bitmap.CompressFormat.JPEG, jpegQuality, stream)
                val jpeg = stream.toByteArray()
                cropped.recycle()
                onFrame?.invoke(jpeg, dstW, dstH, now / 1000.0)
            } finally {
                image.close()
            }
        }, handler)

        virtualDisplay = mp.createVirtualDisplay(
            "FreefallCapture",
            dstW,
            dstH,
            metrics.densityDpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            reader.surface,
            null,
            handler,
        )
        isRunning = true
    }

    private fun stopCapture() {
        isRunning = false
        virtualDisplay?.release()
        virtualDisplay = null
        imageReader?.close()
        imageReader = null
        projection?.stop()
        projection = null
        workerThread?.quitSafely()
        workerThread = null
        workerHandler = null
        onStopped?.invoke()
    }

    override fun onDestroy() {
        stopCapture()
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "run.freefall.mobile.action.START_CAPTURE"
        const val ACTION_STOP = "run.freefall.mobile.action.STOP_CAPTURE"
        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_DATA = "projection_data"
        const val EXTRA_FPS = "fps"
        const val EXTRA_MAX_WIDTH = "max_width"
        const val EXTRA_JPEG_QUALITY = "jpeg_quality"
        private const val CHANNEL_ID = "freefall_screen_capture"
        private const val NOTIFICATION_ID = 4201

        @Volatile
        var isRunning: Boolean = false
        var onFrame: ((jpeg: ByteArray, width: Int, height: Int, capturedTs: Double) -> Unit)? = null
        var onStopped: (() -> Unit)? = null
    }
}
