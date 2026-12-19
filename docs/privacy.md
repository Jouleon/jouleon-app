# Jouleon privacy policy

Last updated: 30 November 2026 · applies to Jouleon 1.1.0 and later on Android, Windows and Linux.

Jouleon is an electro-thermal loss simulation for power electronics. It works **offline by
default**.

## What Jouleon does not do

- No user account, no sign-in.
- No analytics, no tracking, no advertising, no crash reporting to the developer.
- The developer receives **no data** from the app.

## Data that stays on your device

- Your projects (`.jouleon` files) are stored where you save them. On Android you choose the
  location with the system file dialog; Jouleon only gets access to the files you pick.
- Settings, the list of recent files, your own part library, downloaded assistant models and an
  error log are stored in the app's private storage. Uninstalling the app deletes them; they are not included in Android backups or device transfers.
- Calculations run entirely on your device.
- Error reports: the error log stays on your device. After a crash, Jouleon reads what Android
  recorded about it (exit reason and the app's own system log entries) and writes it to the
  error log. Nothing is sent automatically. Only if you tap "Share log" or "Report on GitHub"
  is the log or an excerpt (app version, operating system, device model, error text, possibly
  file names) handed to the app or browser you choose; you see and can edit it before sending.

## On-device assistant (Android)

On phones with Android AICore the local assistant can use **Gemini Nano**, the language model
of the operating system. Prompts and answers are processed on the phone by Android AICore;
Jouleon sends nothing to Google or to the developer. The model itself is downloaded and updated
by the system (Google Play services), not by Jouleon.

## Optional features that use the network

Both are off until you turn them on in *Settings*.

1. **Downloading an assistant model.** When you start a download, Jouleon fetches the model file
   from Hugging Face (`huggingface.co`). Only the file request is sent (as with any download,
   Hugging Face sees your IP address). Their privacy policy: https://huggingface.co/privacy.
   The local assistant then runs on your device without network access.
2. **Cloud assistant (opt-in).** If you enter your own Anthropic API key and agree to the notice
   in the app, your chat messages, the open project and the results of the calculation tools are
   sent over an encrypted connection (HTTPS) to Anthropic's API to generate the answers. The key
   is stored only on your device. Anthropic processes this data under your own API account and
   its terms: https://www.anthropic.com/legal/privacy. You can withdraw consent in the app at any
   time ("Withdraw consent"), which deletes the stored key.
   On desktop you can choose "Claude subscription" instead of an API key: the same data is then
   passed to your own installed Claude Code program, which sends it to Anthropic under your
   Claude plan and Anthropic's terms. Jouleon does not see, store or forward your Claude sign-in.

## Permissions (Android)

- **Internet:** only for the two optional features above.
- **Foreground service:** keeps a running calculation alive for a short time when you switch to
  another app; it shows a notification while it runs.

## Children

Jouleon is an engineering tool and is not directed at children.

## Contact

Questions about this policy: open an issue at https://github.com/jouleon/jouleon/issues or use
the contact e-mail address of the Jouleon entry in Google Play.

## Changes

Changes to this policy are published in this file with a new date.
