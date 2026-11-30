package dev.jouleon.jouleon

import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.common.GenAiException
import com.google.mlkit.genai.prompt.Candidate
import com.google.mlkit.genai.prompt.Content
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.GenerativeModel
import com.google.mlkit.genai.prompt.ModelPreference
import com.google.mlkit.genai.prompt.ModelReleaseStage
import com.google.mlkit.genai.prompt.SystemInstruction
import com.google.mlkit.genai.prompt.generateContentRequest
import com.google.mlkit.genai.prompt.generationConfig
import com.google.mlkit.genai.prompt.modelConfig
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Gemini Nano through Android AICore, reached with the ML Kit GenAI Prompt API (V11-AND-02,
 * same approach as the CERETAU app). The Dart side (`lib/src/features/assistant/gemini_nano.dart`)
 * drives it over the `dev.jouleon/gemini_nano` channel; the Jouleon assistant loop, its tools
 * and the number guard run in Rust and only ask this model for the next reply text.
 *
 * Every call names the model with `stage` (`stable` | `preview`) and `preference`
 * (`fast` | `full`); one client per combination is kept for the activity's lifetime.
 *
 * - `checkStatus {stage, preference}` → `{status, tokenLimit?, baseModel?}`, status one of
 *   available / downloadable / downloading / unavailable;
 * - `download {stage, preference}` → completes once the model is on the device;
 * - `generate {stage, preference, system, prompt, maxTokens}` → `{text, truncated}`;
 * - `close` → releases every client.
 *
 * Failures come back as PlatformExceptions with a German, user-facing message. AICore only
 * serves apps in the foreground and meters inference (BUSY after a burst of requests).
 */
class GeminiNano(messenger: BinaryMessenger) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val channel = MethodChannel(messenger, CHANNEL)
    private val models = HashMap<String, GenerativeModel>()

    init {
        channel.setMethodCallHandler { call, result ->
            @Suppress("UNCHECKED_CAST")
            val args = call.arguments as? Map<String, Any?>
            when (call.method) {
                "checkStatus" -> checkStatus(selection(args), result)
                "download" -> download(selection(args), result)
                "generate" -> generate(
                    selection = selection(args),
                    system = args?.get("system") as? String ?: "",
                    prompt = args?.get("prompt") as? String ?: "",
                    maxTokens = (args?.get("maxTokens") as? Number)?.toInt() ?: DEFAULT_MAX_TOKENS,
                    result = result,
                )
                "close" -> {
                    closeModels()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private data class Selection(val stage: String, val preference: String) {
        val key get() = "$stage/$preference"
    }

    private fun selection(args: Map<String, Any?>?) = Selection(
        stage = (args?.get("stage") as? String)?.takeIf { it == "preview" } ?: "stable",
        preference = (args?.get("preference") as? String)?.takeIf { it == "fast" } ?: "full",
    )

    /** One client per model, created on first use, so a phone without AICore never touches
     *  ML Kit until the user asks. */
    private fun client(selection: Selection): GenerativeModel =
        models.getOrPut(selection.key) {
            Generation.getClient(generationConfig {
                modelConfig = modelConfig {
                    releaseStage = if (selection.stage == "preview") {
                        ModelReleaseStage.PREVIEW
                    } else {
                        ModelReleaseStage.STABLE
                    }
                    preference = if (selection.preference == "fast") {
                        ModelPreference.FAST
                    } else {
                        ModelPreference.FULL
                    }
                }
            })
        }

    private fun checkStatus(selection: Selection, result: MethodChannel.Result) {
        scope.launch {
            try {
                val model = client(selection)
                val status = model.checkStatus()
                val reply = HashMap<String, Any?>()
                reply["status"] = when (status) {
                    FeatureStatus.AVAILABLE -> "available"
                    FeatureStatus.DOWNLOADABLE -> "downloadable"
                    FeatureStatus.DOWNLOADING -> "downloading"
                    else -> "unavailable"
                }
                if (status == FeatureStatus.AVAILABLE) {
                    // Details only; a failure here must not turn a ready model into an error.
                    try {
                        reply["tokenLimit"] = model.getTokenLimit()
                    } catch (_: Exception) {
                    }
                    try {
                        reply["baseModel"] = model.getBaseModelName()
                    } catch (_: Exception) {
                    }
                }
                result.success(reply)
            } catch (e: Exception) {
                // No AICore at all (most phones): report "unavailable" instead of an error.
                result.success(mapOf("status" to "unavailable", "detail" to describe(e)))
            }
        }
    }

    private fun download(selection: Selection, result: MethodChannel.Result) {
        scope.launch {
            try {
                var failure: GenAiException? = null
                client(selection).download().collect { status ->
                    if (status is DownloadStatus.DownloadFailed) failure = status.e
                }
                val e = failure
                if (e != null) result.error("download", describe(e), null) else result.success(null)
            } catch (e: Exception) {
                result.error("download", describe(e), null)
            }
        }
    }

    private fun generate(
        selection: Selection,
        system: String,
        prompt: String,
        maxTokens: Int,
        result: MethodChannel.Result,
    ) {
        if (prompt.isBlank()) {
            result.error("argument", "Leere Anfrage an Gemini Nano.", null)
            return
        }
        scope.launch {
            try {
                val model = client(selection)
                // A model without native system instructions gets them in front of the prompt.
                val nativeSystem = system.isNotBlank() && try {
                    model.isSystemPromptAvailable()
                } catch (_: Exception) {
                    true
                }
                val text = if (!nativeSystem && system.isNotBlank()) "$system\n\n$prompt" else prompt
                val content = Content.Builder().apply { text(text) }.build()
                fun request(budget: Int) = generateContentRequest(content) {
                    if (nativeSystem) systemInstruction = SystemInstruction(system)
                    maxOutputTokens = budget
                    temperature = 0.0f
                }
                val response = try {
                    model.generateContent(request(maxTokens))
                } catch (e: IllegalArgumentException) {
                    // Older Prompt API versions reject output budgets above 256 tokens.
                    if (maxTokens <= LEGACY_MAX_TOKENS) throw e
                    model.generateContent(request(LEGACY_MAX_TOKENS))
                }
                val candidate = response.candidates.firstOrNull()
                result.success(
                    mapOf(
                        "text" to (candidate?.text ?: ""),
                        "truncated" to (candidate?.finishReason == Candidate.FinishReason.MAX_TOKENS),
                    )
                )
            } catch (e: Exception) {
                val code = if (e is GenAiException && e.errorCode == ERROR_BUSY) "busy" else "generation"
                result.error(code, describe(e), null)
            }
        }
    }

    private fun closeModels() {
        for (model in models.values) {
            try {
                model.close()
            } catch (_: Exception) {
            }
        }
        models.clear()
    }

    /** Releases everything; called when the activity goes away. */
    fun dispose() {
        channel.setMethodCallHandler(null)
        scope.cancel()
        closeModels()
    }

    /** A German, user-facing line for an ML Kit failure. */
    private fun describe(e: Exception): String {
        if (e is GenAiException) {
            return when (e.errorCode) {
                ERROR_BUSY -> "Gemini Nano ist gerade ausgelastet oder das KI-Kontingent der App " +
                    "ist kurz aufgebraucht. Bitte kurz warten und Jouleon im Vordergrund lassen."
                ERROR_FEATURE_UNAVAILABLE -> "Dieses Gemini-Nano-Modell gibt es auf diesem " +
                    "Gerät nicht. Ein anderes Modell oder das GGUF-Modell wählen."
                else -> "Gemini Nano: ${e.message?.trim().orEmpty()} (Fehler ${e.errorCode})"
            }
        }
        val message = e.message?.trim().orEmpty()
        return if (message.isEmpty()) "Gemini Nano ist fehlgeschlagen." else "Gemini Nano: $message"
    }

    companion object {
        private const val CHANNEL = "dev.jouleon/gemini_nano"
        private const val DEFAULT_MAX_TOKENS = 512
        private const val LEGACY_MAX_TOKENS = 256
        private const val ERROR_BUSY = 9
        private const val ERROR_FEATURE_UNAVAILABLE = 606
    }
}
