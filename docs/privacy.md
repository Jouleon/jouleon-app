# Jouleon privacy policy

Last updated: 28 December 2026 · applies to Jouleon 1.1.0 and later on Android, Windows and Linux,
and to the web demo.

Jouleon is an electro-thermal loss simulation for power electronics. It works **offline by
default**.

## What Jouleon does not do

- No user account with the developer. (The optional Git workspace can sign in to a Git host you
  choose, see below.)
- No analytics, no tracking, no advertising, no crash reporting to the developer.
- The developer receives **no data** from the app.

## Data that stays on your device

- Your projects (`.jouleon` files) are stored where you save them. On Android you choose the
  location with the system file dialog; Jouleon only gets access to the files you pick.
- Settings, the list of recent files, your own part library, saved conversations with the
  assistant, downloaded assistant models and an error log are stored on the device. On Android they
  are in the app's private storage: uninstalling the app deletes them, and they are not included
  in Android backups or device transfers. On Windows and Linux they are in the folders of your
  user account and stay there after you uninstall Jouleon; the user guide lists the folders
  (section 13), so that you can delete them. You can delete a saved conversation in the app.
- Calculations run entirely on your device.
- Photos of hand-drawn circuits that you take or choose for the import are processed on your
  device and not saved by Jouleon. On Android the camera app and the gallery hand a photo over as a
  temporary file in the app's private storage, which Jouleon deletes after reading it. A photo
  leaves the device only if you let Claude read it, see "Cloud assistant" below.
- Error reports: the error log stays on your device. After a crash, Jouleon reads what Android
  recorded about it (exit reason and the app's own system log entries) and writes it to the
  error log. Nothing is sent automatically. "Share log" hands the whole log to the app you choose.
  "Report on GitHub" first shows the text of the report (error text or the end of the log,
  possibly with file names), which you can edit. When you then choose "Open page", your browser
  opens a page on github.com with this text, the app version and the operating system in its
  address, so GitHub receives them. The report becomes public only when you submit it there.

## On-device assistant (Android)

On phones with Android AICore the local assistant can use **Gemini Nano**, the language model
of the operating system. Prompts and answers are processed on the phone by Android AICore;
Jouleon sends nothing to Google or to the developer. The model itself is downloaded and updated
by the system (Google Play services), not by Jouleon.

## Web demo

The [web demo](https://jouleon.github.io/jouleon/) calculates in your browser and sends your
projects nowhere. GitHub, which hosts the page, sees your IP address when you open it. If you
press "Load model" or "Load and ask", your browser downloads the assistant's language model from
Hugging Face (`huggingface.co` and its download servers) and its program for the graphics card from GitHub
(`raw.githubusercontent.com`); as with any download, both see your IP address. The model then runs
on your graphics card: your questions and the answers stay in the browser tab. The model, or the
part of it that was downloaded before you cancelled, stays in the browser's storage until you delete it, with the bin button in the sidebar or with the browser's
site data.

## Optional features that use the network

All are off until you set them up in *Settings*.

1. **Downloading an assistant model.** When you start a download, Jouleon fetches the model file
   from Hugging Face (`huggingface.co`). Only the file request is sent (as with any download,
   Hugging Face sees your IP address). Their privacy policy: https://huggingface.co/privacy.
   The local assistant then runs on your device without network access.
2. **Cloud assistant (opt-in).** If you enter your own Anthropic API key and agree to the notice
   in the app, your chat messages, the open project and the results of the calculation tools are
   sent over an encrypted connection (HTTPS) to Anthropic's API to generate the answers. The key
   is stored only on your device, in the key store of the operating system (on Linux without one,
   in a settings file that only your user account can read). Anthropic processes this data under your own API account and
   its terms: https://www.anthropic.com/legal/privacy. You can withdraw consent in the app at any
   time ("Withdraw consent"), which deletes the stored key.
   On desktop you can choose "Claude subscription" instead of an API key: the same data is then
   passed to your own installed Claude Code program, which sends it to Anthropic under your
   Claude plan and Anthropic's terms. Jouleon does not see, store or forward your Claude sign-in.
   "Read with Claude" in the import of a hand-drawn circuit sends the photo the same way. The app
   asks each time; the photo is drawn anew before, so that it holds no place, time or camera data.
3. **Git workspace.** If you connect a workspace to a Git host or server of your choice (for
   example GitHub), Jouleon sends your projects, your own part library and the author name and
   e-mail address you entered to that host, and fetches changes from it. In automatic mode this
   also happens by itself after a save; if you turn on "Sync in the background" (Android, off
   by default), also about every hour while the app is not open. In manual mode your files are
   sent only when you press the button. On
   GitHub, Jouleon also creates pull requests and releases (with the project file and the PDF
   report) when you ask for them. Who can read the data depends on your repository; the host's
   own privacy policy applies. The sign-in token is stored only in the key store of your
   operating system and sent only to that host (for GitHub also to its programming interface at
   `api.github.com` and `uploads.github.com`). "Sign out" deletes it.
   If the workspace uses team libraries, Jouleon fetches them by itself, in both modes. A library
   on another server than the workspace is contacted only after you allowed it on this device;
   that server then sees your IP address and, if you signed in to it, that sign-in.
4. **MCP server (Windows and Linux).** If you switch it on, programs on your computer that know its
   token, for example an AI agent you set up, can read the open project and use the calculation
   tools. The server accepts connections from your computer only. What such a program does with
   the data is governed by its own terms.

## Permissions (Android)

- **Internet** and **network state:** only for the optional features above.
- **Run at startup** and **wake lock:** used by Android's WorkManager to run the background sync
  of a Git workspace; nothing is scheduled until you turn it on.
- **Foreground service:** keeps a running calculation alive for a short time when you switch to
  another app; it shows a notification while it runs.

## Children

Jouleon is an engineering tool and is not directed at children.

## Contact

Questions about this policy: open an issue at https://github.com/jouleon/jouleon/issues or use
the contact e-mail address of the Jouleon entry in Google Play.

## Changes

Changes to this policy are published in this file with a new date.
