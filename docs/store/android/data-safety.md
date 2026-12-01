# Play Console: App content answers

Based on what the app does in v1.1.0 (see [docs/privacy.md](../../privacy.md)). Re-check when a
feature that uses the network is added.

## Privacy policy

URL of the public copy of `docs/privacy.md` (see [README.md](README.md)).

## Ads

No, the app contains no ads.

## App access

All functionality is available without special access (no login).

## Content rating (IARC questionnaire)

Category: *Utility, productivity, communication or other*. Answer **No** to all questions
(no violence, sexuality, gambling, user-to-user communication, location sharing, purchases).
The cloud assistant generates text only for the user from the user's own API account; there is
no sharing between users. Expected rating: PEGI 3 / Everyone.

## Target audience

18 and over (engineering tool). Not designed for children.

## Data safety

- **Does your app collect or share any of the required user data types?** **Yes** (only because
  of the optional cloud assistant; without it nothing leaves the device).
- **Is all of the user data collected by your app encrypted in transit?** Yes (HTTPS).
- **Do you provide a way for users to request that their data is deleted?** Yes: withdrawing
  consent in the app deletes the stored key; chats are not stored by the developer. Data sent to
  Anthropic is governed by the user's own Anthropic account.

Data types:

| Data type | Collected | Shared | Optional | Purpose |
|-----------|-----------|--------|----------|---------|
| App activity → *Other user-generated content* (chat messages, project data sent to the cloud assistant) | Yes, processed ephemerally | No (sent to a service the user chose with their own key, on their request) | Yes, opt-in | App functionality |

The local assistant with Gemini Nano (Android AICore) runs on the device and sends nothing off
it; it is not a data collection. The app uses the ML Kit GenAI Prompt API for it.

Everything else (location, personal info, financial info, contacts, files and docs, device IDs,
crash logs, diagnostics): **not collected**. Projects and logs stay on the device. The model
download from Hugging Face sends no user data.

## Foreground service

`RunService` uses the type **shortService** (Android 14+), which needs no foreground service
permission declaration in the Play Console. If the console still asks: *Short service – keeps a
user-started calculation running for a short time after the user leaves the app; a notification
is shown while it runs.*

## Government app / financial features / health

No.
