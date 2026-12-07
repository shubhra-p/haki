package com.example.haki

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger

/**
 * Native Android Text-to-Speech bridge backing Haki's modular TTS engine interface.
 */
class TtsHandler(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, TextToSpeech.OnInitListener {

    companion object {
        const val CHANNEL_NAME = "com.example.haki/tts"
    }

    private val channel = MethodChannel(messenger, CHANNEL_NAME)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val utteranceCounter = AtomicInteger(0)

    private var tts: TextToSpeech? = null
    private var isInitialized = false
    private var isInitializing = false
    private var initFailed = false
    private val pendingInitCallbacks = mutableListOf<(Boolean) -> Unit>()

    init {
        channel.setMethodCallHandler(this)
        ensureInitialized {}
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "speak" -> handleSpeak(call, result)
            "stop" -> handleStop(result)
            "isLanguageAvailable" -> handleIsLanguageAvailable(call, result)
            else -> result.notImplemented()
        }
    }

    private fun ensureInitialized(onReady: (Boolean) -> Unit) {
        if (isInitialized && tts != null) {
            onReady(true)
            return
        }

        if (initFailed && !isInitializing) {
            // Allow retrying initialization if the engine previously failed.
            tts?.shutdown()
            tts = null
            initFailed = false
        }

        pendingInitCallbacks.add(onReady)
        if (!isInitializing) {
            isInitializing = true
            try {
                tts = TextToSpeech(context.applicationContext, this)
            } catch (_: Exception) {
                isInitializing = false
                initFailed = true
                drainInitCallbacks(false)
            }
        }
    }

    override fun onInit(status: Int) {
        isInitializing = false
        if (status == TextToSpeech.SUCCESS && tts != null) {
            isInitialized = true
            initFailed = false
            tts?.setOnUtteranceProgressListener(
                object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {
                        mainHandler.post {
                            channel.invokeMethod("onStart", utteranceId)
                        }
                    }

                    override fun onDone(utteranceId: String?) {
                        mainHandler.post {
                            channel.invokeMethod("onDone", utteranceId)
                        }
                    }

                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) {
                        mainHandler.post {
                            channel.invokeMethod(
                                "onError",
                                mapOf(
                                    "utteranceId" to utteranceId,
                                    "errorCode" to -1,
                                ),
                            )
                        }
                    }

                    override fun onError(utteranceId: String?, errorCode: Int) {
                        mainHandler.post {
                            channel.invokeMethod(
                                "onError",
                                mapOf(
                                    "utteranceId" to utteranceId,
                                    "errorCode" to errorCode,
                                ),
                            )
                        }
                    }

                    override fun onStop(utteranceId: String?, interrupted: Boolean) {
                        mainHandler.post {
                            channel.invokeMethod("onDone", utteranceId)
                        }
                    }
                },
            )
            drainInitCallbacks(true)
        } else {
            isInitialized = false
            initFailed = true
            drainInitCallbacks(false)
        }
    }

    private fun drainInitCallbacks(success: Boolean) {
        val callbacks = pendingInitCallbacks.toList()
        pendingInitCallbacks.clear()
        callbacks.forEach { it(success) }
    }

    private fun handleSpeak(call: MethodCall, result: MethodChannel.Result) {
        val text = call.argument<String>("text")?.trim().orEmpty()
        if (text.isEmpty()) {
            result.error("EMPTY_TEXT", "Cannot speak empty text.", null)
            return
        }

        val languageTag = call.argument<String>("languageTag")?.trim()
        val speechRate = (call.argument<Double>("speechRate") ?: 0.92).toFloat().coerceIn(0.25f, 2.5f)
        val pitch = (call.argument<Double>("pitch") ?: 1.0).toFloat().coerceIn(0.5f, 2.0f)

        ensureInitialized { ready ->
            val engine = tts
            if (!ready || engine == null) {
                result.error(
                    "TTS_INIT_FAILED",
                    "Android Text-to-Speech engine is unavailable on this device.",
                    null,
                )
                return@ensureInitialized
            }

            val languageError = applyLanguage(engine, languageTag)
            if (languageError != null) {
                result.error(languageError.first, languageError.second, null)
                return@ensureInitialized
            }

            engine.setSpeechRate(speechRate)
            engine.setPitch(pitch)

            val utteranceId = "haki_tts_${utteranceCounter.incrementAndGet()}"
            val speakResult = engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, utteranceId)
            if (speakResult == TextToSpeech.ERROR) {
                result.error(
                    "SPEAK_FAILED",
                    "Failed to queue Text-to-Speech playback.",
                    null,
                )
            } else {
                result.success(true)
            }
        }
    }

    private fun handleStop(result: MethodChannel.Result) {
        tts?.stop()
        result.success(true)
    }

    private fun handleIsLanguageAvailable(call: MethodCall, result: MethodChannel.Result) {
        val languageTag = call.argument<String>("languageTag")?.trim().orEmpty()
        if (languageTag.isEmpty()) {
            result.success(false)
            return
        }

        ensureInitialized { ready ->
            val engine = tts
            if (!ready || engine == null) {
                result.success(false)
                return@ensureInitialized
            }

            val available = resolveLocaleAvailability(engine, languageTag).first >= 0
            result.success(available)
        }
    }

    /**
     * Attempts to set the requested BCP-47 locale, falling back to its base language tag if
     * country-specific data is missing. Returns a (code, message) pair on failure, or null on success.
     */
    private fun applyLanguage(engine: TextToSpeech, languageTag: String?): Pair<String, String>? {
        if (languageTag.isNullOrBlank()) {
            val defaultResult = engine.setLanguage(Locale.getDefault())
            return if (defaultResult >= 0) {
                null
            } else {
                "LANGUAGE_NOT_SUPPORTED" to "Default Text-to-Speech language is not supported."
            }
        }

        val (status, resolvedLocale) = resolveLocaleAvailability(engine, languageTag)
        if (status >= 0 && resolvedLocale != null) {
            val setStatus = engine.setLanguage(resolvedLocale)
            if (setStatus >= 0) {
                return null
            }
        }

        return if (status == TextToSpeech.LANG_MISSING_DATA) {
            "LANGUAGE_MISSING_DATA" to
                "Voice data for \"$languageTag\" is missing. Download it in Android Text-to-Speech settings."
        } else {
            "LANGUAGE_NOT_SUPPORTED" to
                "Language \"$languageTag\" is not supported by your device's Text-to-Speech engine."
        }
    }

    private fun resolveLocaleAvailability(
        engine: TextToSpeech,
        languageTag: String,
    ): Pair<Int, Locale?> {
        val candidates = mutableListOf<Locale>()
        val requested = Locale.forLanguageTag(languageTag)
        if (requested.language.isNotEmpty()) {
            candidates.add(requested)
            val baseLocale = Locale.Builder().setLanguage(requested.language).build()
            if (baseLocale != requested) {
                candidates.add(baseLocale)
            }
            if (requested.language == "zh" && requested != Locale.SIMPLIFIED_CHINESE) {
                candidates.add(Locale.SIMPLIFIED_CHINESE)
            }
        }

        var lastStatus = TextToSpeech.LANG_NOT_SUPPORTED
        for (candidate in candidates) {
            val availability = engine.isLanguageAvailable(candidate)
            if (availability >= 0) {
                return availability to candidate
            }
            // Prefer reporting LANG_MISSING_DATA if any candidate has missing data rather than not supported.
            if (availability == TextToSpeech.LANG_MISSING_DATA ||
                lastStatus == TextToSpeech.LANG_NOT_SUPPORTED
            ) {
                lastStatus = availability
            }
        }

        return lastStatus to null
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pendingInitCallbacks.clear()
        tts?.stop()
        tts?.shutdown()
        tts = null
        isInitialized = false
        isInitializing = false
    }
}
