package run.freefall.freefall_mobile

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private lateinit var secureStorage: SecureStorageHelper
    private lateinit var audioEngine: AudioEngine

    private var audioSink: EventChannel.EventSink? = null
    private var screenSink: EventChannel.EventSink? = null
    private var interruptionSink: EventChannel.EventSink? = null

    private var pendingMicResult: MethodChannel.Result? = null
    private var pendingNotifResult: MethodChannel.Result? = null
    private var pendingCaptureResult: MethodChannel.Result? = null
    private var pendingCaptureFps: Double = 1.0
    private var pendingCaptureMaxWidth: Int = 1080
    private var pendingCaptureJpegQuality: Int = 65

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        secureStorage = SecureStorageHelper(applicationContext)
        audioEngine = AudioEngine(
            context = applicationContext,
            onPcmChunk = { chunk ->
                mainHandler.post { audioSink?.success(chunk) }
            },
            onInterruption = { state ->
                mainHandler.post { interruptionSink?.success(state) }
            },
        )

        ScreenCaptureService.onFrame = { jpeg, width, height, capturedTs ->
            mainHandler.post {
                screenSink?.success(
                    mapOf(
                        "jpeg" to jpeg,
                        "width" to width,
                        "height" to height,
                        "capturedTs" to capturedTs,
                    ),
                )
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            SECURE_STORAGE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "write" -> {
                    val key = call.argument<String>("key")
                    val value = call.argument<String>("value")
                    if (key.isNullOrEmpty() || value == null) {
                        result.error("bad_args", "key and value required", null)
                    } else {
                        try {
                            secureStorage.write(key, value)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("keystore_error", e.message, null)
                        }
                    }
                }
                "read" -> {
                    val key = call.argument<String>("key")
                    result.success(if (key.isNullOrEmpty()) null else secureStorage.read(key))
                }
                "delete" -> {
                    val key = call.argument<String>("key")
                    if (!key.isNullOrEmpty()) secureStorage.delete(key)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PLATFORM_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getCapabilities" -> result.success(
                    mapOf(
                        "platformName" to "Android ${Build.VERSION.RELEASE}",
                        "screenShareSupported" to true,
                        "screenShareNote" to "Uses Android MediaProjection with a persistent notification and Stop action.",
                        "accessibilitySupported" to true,
                        "accessibilityNote" to "Optional opt-in read-only AccessibilityService. Password fields are excluded.",
                        "inputInjectionSupported" to false,
                        "inputInjectionNote" to "Remote control actions execute on a paired desktop Freefall host after confirmation.",
                        "voicePlaybackSupported" to true,
                        "secureStorageLabel" to "Android Keystore (AES-256-GCM)",
                    ),
                )
                "getPermissionStatus" -> result.success(
                    mapOf(
                        "microphoneGranted" to hasPermission(Manifest.permission.RECORD_AUDIO),
                        "notificationsGranted" to hasNotificationPermission(),
                        "accessibilityEnabled" to FreefallAccessibilityService.isConnected,
                        "screenShareActive" to ScreenCaptureService.isRunning,
                    ),
                )
                "requestMicrophonePermission" -> {
                    if (hasPermission(Manifest.permission.RECORD_AUDIO)) {
                        result.success(true)
                    } else {
                        pendingMicResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            REQ_MIC,
                        )
                    }
                }
                "requestNotificationPermission" -> {
                    if (hasNotificationPermission()) {
                        result.success(true)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        pendingNotifResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            REQ_NOTIF,
                        )
                    } else {
                        result.success(true)
                    }
                }
                "openAppSettings" -> {
                    val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                        data = Uri.fromParts("package", packageName, null)
                    }
                    startActivity(intent)
                    result.success(null)
                }
                "openAccessibilitySettings" -> {
                    startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                    result.success(null)
                }
                "getAppDataDirectory" -> result.success(filesDir.absolutePath)
                "startAudioRecording" -> {
                    val rate = call.argument<Int>("sampleRateHz") ?: 24000
                    result.success(audioEngine.startRecording(rate))
                }
                "stopAudioRecording" -> {
                    audioEngine.stopRecording()
                    result.success(null)
                }
                "playVoiceOutChunk" -> {
                    val pcm = call.argument<ByteArray>("pcm16")
                    if (pcm != null) {
                        audioEngine.playVoiceChunk(pcm)
                    }
                    result.success(null)
                }
                "stopVoiceOut" -> {
                    audioEngine.stopPlayback()
                    result.success(null)
                }
                "startScreenShare" -> {
                    pendingCaptureFps = call.argument<Double>("fps") ?: 1.0
                    pendingCaptureMaxWidth = call.argument<Int>("maxWidth") ?: 1080
                    pendingCaptureJpegQuality = call.argument<Int>("jpegQuality") ?: 65
                    pendingCaptureResult = result
                    val mgr = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                    @Suppress("DEPRECATION")
                    startActivityForResult(mgr.createScreenCaptureIntent(), REQ_MEDIA_PROJECTION)
                }
                "stopScreenShare" -> {
                    val stopIntent = Intent(this, ScreenCaptureService::class.java).apply {
                        action = ScreenCaptureService.ACTION_STOP
                    }
                    startService(stopIntent)
                    result.success(null)
                }
                "snapshotAccessibility" -> {
                    val svc = FreefallAccessibilityService.instance
                    result.success(svc?.snapshotElements() ?: emptyList<Map<String, Any?>>())
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    audioSink = events
                }

                override fun onCancel(arguments: Any?) {
                    audioSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, SCREEN_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    screenSink = events
                }

                override fun onCancel(arguments: Any?) {
                    screenSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, INTERRUPTIONS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    interruptionSink = events
                }

                override fun onCancel(arguments: Any?) {
                    interruptionSink = null
                }
            })
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        when (requestCode) {
            REQ_MIC -> {
                pendingMicResult?.success(granted)
                pendingMicResult = null
            }
            REQ_NOTIF -> {
                pendingNotifResult?.success(granted)
                pendingNotifResult = null
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_MEDIA_PROJECTION) {
            val pending = pendingCaptureResult
            pendingCaptureResult = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                val startIntent = Intent(this, ScreenCaptureService::class.java).apply {
                    action = ScreenCaptureService.ACTION_START
                    putExtra(ScreenCaptureService.EXTRA_RESULT_CODE, resultCode)
                    putExtra(ScreenCaptureService.EXTRA_DATA, data)
                    putExtra(ScreenCaptureService.EXTRA_FPS, pendingCaptureFps)
                    putExtra(ScreenCaptureService.EXTRA_MAX_WIDTH, pendingCaptureMaxWidth)
                    putExtra(ScreenCaptureService.EXTRA_JPEG_QUALITY, pendingCaptureJpegQuality)
                }
                ContextCompat.startForegroundService(this, startIntent)
                pending?.success(true)
            } else {
                pending?.success(false)
            }
        }
    }

    override fun onDestroy() {
        ScreenCaptureService.onFrame = null
        audioEngine.release()
        super.onDestroy()
    }

    private fun hasPermission(permission: String): Boolean {
        return ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED
    }

    private fun hasNotificationPermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            hasPermission(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            true
        }
    }

    private companion object {
        const val PLATFORM_CHANNEL = "run.freefall.mobile/platform"
        const val SECURE_STORAGE_CHANNEL = "run.freefall.mobile/secure_storage"
        const val AUDIO_CHANNEL = "run.freefall.mobile/audio_in"
        const val SCREEN_CHANNEL = "run.freefall.mobile/screen_frames"
        const val INTERRUPTIONS_CHANNEL = "run.freefall.mobile/audio_interruptions"
        const val REQ_MIC = 2001
        const val REQ_NOTIF = 2002
        const val REQ_MEDIA_PROJECTION = 2003
    }
}
