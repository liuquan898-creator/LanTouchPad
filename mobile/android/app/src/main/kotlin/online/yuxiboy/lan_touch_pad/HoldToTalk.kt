package online.yuxiboy.lan_touch_pad

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import org.vosk.android.StorageService
import java.util.concurrent.Executors

/** A session ends with the user's finger, not with a recognizer endpoint. */
internal class HoldToTalk(private val activity: Activity, private val channel: MethodChannel) {
    private companion object {
        const val RATE = 16000
        const val MIC = Manifest.permission.RECORD_AUDIO
        const val REQUEST_MIC = 7101
    }

    private class Session(val result: MethodChannel.Result) {
        @Volatile var stopped = false
        @Volatile var canceled = false
        var recorder: AudioRecord? = null
        var cloud: DoubaoStream? = null
    }

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val key = DoubaoKey(activity.applicationContext)
    val hasDoubaoKey get() = key.configured
    private var active: Session? = null
    private var model: Model? = null // accessed only on worker

    init {
        // Load weights before the first hold. No microphone is opened here.
        if (!hasDoubaoKey) worker.execute {
            runCatching { loadModel() }
                .onSuccess { Log.i("LanTouchPad", "Offline voice model ready") }
                .onFailure { Log.w("LanTouchPad", "Voice model unavailable", it) }
        }
    }

    fun saveDoubaoKey(value: String?, result: MethodChannel.Result) {
        if (active != null) {
            result.error("busy", "Dictation is active", null)
            return
        }
        worker.execute {
            val outcome = runCatching { key.save(value) }
            if (outcome.isSuccess && value != null) {
                model?.close()
                model = null
            }
            main.post {
                if (outcome.isSuccess) result.success(null)
                else result.error("doubao_key", "Cannot update key", null)
            }
        }
    }

    private fun loadModel(): Model {
        val context = activity.applicationContext
        return model ?: Model(StorageService.sync(context, "voice-cn", "dictation")).also { model = it }
    }

    fun start(result: MethodChannel.Result) {
        if (active != null || !activity.hasWindowFocus()) {
            result.error("busy", "Speech input unavailable", null)
            return
        }
        if (activity.checkSelfPermission(MIC) != PackageManager.PERMISSION_GRANTED) {
            val prefs = activity.getSharedPreferences("controls", Activity.MODE_PRIVATE)
            if (prefs.getBoolean("askedForMic", false) && !activity.shouldShowRequestPermissionRationale(MIC)) {
                result.error("voice_microphone_denied", "Microphone permission disabled", null)
            } else {
                prefs.edit().putBoolean("askedForMic", true).apply()
                activity.requestPermissions(arrayOf(MIC), REQUEST_MIC)
                // The dialog interrupts the touch. Never start recording on a permission callback.
                result.error("permission_requested", "Hold again after granting permission", null)
            }
            return
        }
        val session = Session(result)
        active = session
        worker.execute {
            val outcome = runCatching { listen(session) }
            main.post {
                if (active !== session) return@post
                active = null
                val error = outcome.exceptionOrNull()
                when {
                    session.canceled -> result.success(null)
                    error is DoubaoFailure -> result.error(error.reason, "Doubao ASR unavailable", null)
                    error != null -> result.error("voice_failed", "Cannot start dictation", null)
                    else -> result.success(outcome.getOrNull())
                }
            }
        }
    }

    fun stop(cancel: Boolean) {
        val session = active ?: return
        synchronized(session) {
            if (cancel) {
                session.canceled = true
                session.cloud?.close()
            }
            if (session.stopped) return
            session.stopped = true
            // Unblock a pending read immediately. The worker finishes decoding buffered speech.
            session.recorder?.let { runCatching { it.stop() } }
        }
    }

    private fun preview(session: Session, text: String) {
        main.post {
            if (active === session && !session.stopped) channel.invokeMethod("voicePreview", text)
        }
    }

    @SuppressLint("MissingPermission") // Checked by start() immediately before scheduling.
    private fun listen(session: Session): String? {
        val apiKey = key.read()
        if (session.stopped) return null
        val engine = if (apiKey != null) {
            synchronized(session) {
                if (session.stopped) return null
                DoubaoStream(apiKey, { preview(session, it) }).also { session.cloud = it }
            }
        } else OfflineDictation(loadModel()) { preview(session, it) }
        engine.use { recognizer ->
            val mono = AudioFormat.CHANNEL_IN_MONO
            val pcm = AudioFormat.ENCODING_PCM_16BIT
            val size = maxOf(RATE * 2, AudioRecord.getMinBufferSize(RATE, mono, pcm))
            val mic = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, mono, pcm, size)
            try {
                synchronized(session) {
                    if (session.stopped) return null
                    mic.startRecording()
                    check(mic.recordingState == AudioRecord.RECORDSTATE_RECORDING)
                    session.recorder = mic
                }
                preview(session, "")
                val buffer = ShortArray(RATE / 10)
                while (!session.stopped) {
                    val count = mic.read(buffer, 0, buffer.size)
                    if (session.canceled || (count <= 0 && session.stopped)) break
                    check(count > 0)
                    recognizer.accept(buffer, count)
                }
            } finally {
                synchronized(session) {
                    session.recorder = null
                    mic.release()
                }
            }
            if (session.canceled) return null
            return recognizer.finish()
        }
    }

    fun close() {
        stop(cancel = true)
        active?.result?.success(null)
        active = null
        worker.execute { model?.close() }
        worker.shutdown()
    }
}

private class OfflineDictation(weights: Model, private val preview: (String) -> Unit) : Dictation {
    private val recognizer = Recognizer(weights, 16000f)
    private val text = StringBuilder()
    private var last = ""
    private fun words(json: String, key: String) = JSONObject(json).optString(key).replace(" ", "")
    private fun append(sentence: String) {
        if (sentence.isEmpty()) return
        if (text.isNotEmpty()) text.append('，')
        text.append(sentence)
    }

    override fun accept(samples: ShortArray, count: Int) {
        val partial = if (recognizer.acceptWaveForm(samples, count)) {
            append(words(recognizer.result, "text"))
            ""
        } else words(recognizer.partialResult, "partial")
        val current = (text.takeLast(80).toString() + partial).takeLast(80)
        if (current != last) {
            preview(current)
            last = current
        }
    }

    override fun finish(): String {
        append(words(recognizer.finalResult, "text"))
        return text.toString()
    }

    override fun close() = recognizer.close()
}
