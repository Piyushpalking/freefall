package run.freefall.freefall_mobile

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/**
 * Handles PCM16 24 kHz mono microphone recording and streaming voice playback
 * with audio focus interruption notifications.
 */
class AudioEngine(
    context: Context,
    private val onPcmChunk: (ByteArray) -> Unit,
    private val onInterruption: (String) -> Unit,
) {
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val recording = AtomicBoolean(false)
    private var recordThread: Thread? = null
    private var audioRecord: AudioRecord? = null
    private var audioTrack: AudioTrack? = null
    private var focusRequest: AudioFocusRequest? = null

    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK,
            -> onInterruption("began")
            AudioManager.AUDIOFOCUS_GAIN -> onInterruption("ended")
        }
    }

    @SuppressLint("MissingPermission")
    fun startRecording(sampleRateHz: Int = DEFAULT_SAMPLE_RATE): Boolean {
        if (recording.get()) return true
        val channelConfig = AudioFormat.CHANNEL_IN_MONO
        val encoding = AudioFormat.ENCODING_PCM_16BIT
        val minBuf = AudioRecord.getMinBufferSize(sampleRateHz, channelConfig, encoding)
        if (minBuf <= 0) return false
        val chunkBytes = (sampleRateHz / 10) * 2 // 100ms PCM16 mono
        val bufferSize = maxOf(minBuf, chunkBytes * 2)

        val record = try {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                sampleRateHz,
                channelConfig,
                encoding,
                bufferSize,
            )
        } catch (_: SecurityException) {
            return false
        }

        if (record.state != AudioRecord.STATE_INITIALIZED) {
            record.release()
            return false
        }

        requestFocus()
        audioRecord = record
        recording.set(true)
        record.startRecording()

        recordThread = thread(name = "freefall-audio-in", isDaemon = true) {
            val buf = ByteArray(chunkBytes)
            while (recording.get()) {
                val read = record.read(buf, 0, buf.size)
                if (read > 0) {
                    val aligned = read - (read % 2)
                    if (aligned > 0) {
                        onPcmChunk(buf.copyOf(aligned))
                    }
                } else if (read < 0) {
                    break
                }
            }
        }
        return true
    }

    fun stopRecording() {
        recording.set(false)
        val record = audioRecord
        audioRecord = null
        try {
            record?.stop()
        } catch (_: IllegalStateException) {
        }
        record?.release()
        recordThread = null
        abandonFocus()
    }

    @Synchronized
    fun playVoiceChunk(pcm16: ByteArray, sampleRateHz: Int = DEFAULT_SAMPLE_RATE) {
        if (pcm16.isEmpty()) return
        val aligned = pcm16.size - (pcm16.size % 2)
        if (aligned <= 0) return
        val track = ensureTrack(sampleRateHz) ?: return
        if (track.playState != AudioTrack.PLAYSTATE_PLAYING) {
            track.play()
        }
        track.write(pcm16, 0, aligned)
    }

    @Synchronized
    fun stopPlayback() {
        val track = audioTrack
        audioTrack = null
        try {
            track?.pause()
            track?.flush()
            track?.stop()
        } catch (_: IllegalStateException) {
        }
        track?.release()
    }

    private fun ensureTrack(sampleRateHz: Int): AudioTrack? {
        audioTrack?.let {
            if (it.state == AudioTrack.STATE_INITIALIZED) return it
        }
        val minBuf = AudioTrack.getMinBufferSize(
            sampleRateHz,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuf <= 0) return null
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANT)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setSampleRate(sampleRateHz)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build(),
            )
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setBufferSizeInBytes(maxOf(minBuf, sampleRateHz * 2))
            .build()
        if (track.state != AudioTrack.STATE_INITIALIZED) {
            track.release()
            return null
        }
        audioTrack = track
        return track
    }

    private fun requestFocus() {
        val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
            .setOnAudioFocusChangeListener(focusListener)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANT)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build(),
            )
            .build()
        focusRequest = req
        audioManager.requestAudioFocus(req)
    }

    private fun abandonFocus() {
        focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
        focusRequest = null
    }

    fun release() {
        stopRecording()
        stopPlayback()
    }

    private companion object {
        const val DEFAULT_SAMPLE_RATE = 24000
    }
}
