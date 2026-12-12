package dev.jouleon.jouleon

import java.util.Locale

/**
 * User-facing texts that come from the Android side (notifications, Gemini Nano errors).
 * English by default, German when the device language is German, like the app's own default.
 */
internal object Texts {
    private val german: Boolean
        get() = Locale.getDefault().language == "de"

    private fun pick(en: String, de: String) = if (german) de else en

    val running get() = pick("Jouleon is calculating", "Jouleon rechnet")
    val runningInBackground get() =
        pick(
            "The calculation keeps running in the background.",
            "Die Berechnung läuft im Hintergrund weiter.",
        )
    val nanoBusy get() = pick(
        "Gemini Nano is busy right now or the app's AI quota is used up for a moment. " +
            "Wait a little and keep Jouleon in the foreground.",
        "Gemini Nano ist gerade ausgelastet oder das KI-Kontingent der App ist kurz " +
            "aufgebraucht. Bitte kurz warten und Jouleon im Vordergrund lassen.",
    )
    val nanoUnavailable get() = pick(
        "This Gemini Nano model is not available on this device. " +
            "Choose another model or the GGUF model.",
        "Dieses Gemini-Nano-Modell gibt es auf diesem Gerät nicht. Ein anderes Modell oder das " +
            "GGUF-Modell wählen.",
    )
    val nanoFailed get() = pick("Gemini Nano failed.", "Gemini Nano ist fehlgeschlagen.")
    fun nanoError(message: String, code: Int) =
        pick("Gemini Nano: $message (error $code)", "Gemini Nano: $message (Fehler $code)")
}
