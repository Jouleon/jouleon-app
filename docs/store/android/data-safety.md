# Play Console: App content answers

Based on what the app does in v3.14.0 and later (see [docs/privacy.md](../../privacy.md)). Re-check when a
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
  of the optional cloud assistant and the optional Git workspace; without them nothing leaves the
  device).
- **Is all of the user data collected by your app encrypted in transit?** Yes (HTTPS).
- **Do you provide a way for users to request that their data is deleted?** Yes: withdrawing
  consent in the app deletes the stored key; chats are not stored by the developer. Data sent to
  Anthropic is governed by the user's own Anthropic account.

Data types:

| Data type | Collected | Shared | Optional | Purpose |
|-----------|-----------|--------|----------|---------|
| App activity → *Other user-generated content* (chat messages, project data sent to the cloud assistant) | Yes, processed ephemerally | No (sent to a service the user chose with their own key, on their request) | Yes, opt-in | App functionality |
| Photos and videos → *Photos* (photo of a hand-drawn circuit, only with "Read with Claude", asked each time) | Yes, processed ephemerally | No (as above) | Yes, opt-in | App functionality |
| Personal info → *Name* and *Email address* (author of the commits in a Git workspace, as the user entered them) | Yes | No (sent to a Git host the user chose and signed in to) | Yes, opt-in | App functionality |
| Files and docs (projects and own part library in a Git workspace) | Yes | No (as above) | Yes, opt-in | App functionality |

The local assistant with Gemini Nano (Android AICore) runs on the device and sends nothing off
it; it is not a data collection. The app uses the ML Kit GenAI Prompt API for it.

Everything else (location, financial info, contacts, device IDs, crash logs, diagnostics): **not
collected**. Without a Git workspace and the cloud assistant, projects stay on the device; the log
leaves it only when the user shares it or reports a problem. The model download from Hugging Face
sends no user data.

The optional Git workspace (since 3.0) sends projects, the own part library and the author name
and e-mail address the user entered to a Git host the user chose and signed in to, also from the
background sync (WorkManager, about hourly, off by default). The developer receives
nothing. The table declares this transfer to be on the safe side; check in the Play Console whether
the exception for user-initiated transfers applies.

## Foreground service

`RunService` uses the type **specialUse** (Android 14+, since v2.8.0, issue #223) with the
permission `FOREGROUND_SERVICE_SPECIAL_USE`, plus `WAKE_LOCK` for a partial wake lock while a run
is active. The earlier type shortService ended long transient and field runs after about three
minutes. The Play Console asks for a foreground service declaration; suggested answer:

- Type: *Special use*.
- Description: *Keeps a simulation run that the user started (electro-thermal loss or 2D field
  calculation) going while the user leaves the app. The calculation runs on the device only. A
  notification is shown while it runs; the service ends when the calculation finishes or the user
  cancels it.*
- Why no other type fits: the work is a local CPU calculation, not a data transfer (dataSync),
  media processing or a short task (shortService, limited to about three minutes).
- Video: a screen recording that starts a long field transient, leaves the app and shows the
  notification.

## Government app / financial features / health

No.
