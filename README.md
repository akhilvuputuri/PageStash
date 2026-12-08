# PageStash

PageStash (formerly Offline Reader; bundle identifiers and `offlinereader://` links keep the original name; the repository was renamed `akhilvuputuri/PageStash` on 15 October 2026).

A private iPhone reading library that accepts articles and agent-prepared briefs, downloads text and images in the background, and opens local content without internet.

Native SwiftUI app · TypeScript backend · PostgreSQL · private object storage · authenticated HTTP/MCP ingestion.

## Current status

Implemented: sign-in, library, URL submission, asynchronous article extraction and supported images, Markdown briefs, local reader, persistent download queue, background refresh registration, integrity verification, reading position, search, collections, archive/delete, download removal, credential creation/revocation, OAuth and the four MCP tools (saved-article listing only with the owner's per-connection opt-in).

The backend is deployed on Northflank Free with Supabase PostgreSQL; live health, anonymous-access rejection, and MCP discovery pass. The native app compiles for both a simulator and an unsigned iPhone build. Simulator checks passed for sign-in, article text/images, an MCP-created brief, cached reading after restarting with the local server stopped, reading position, search, offline edits and download removal/retry. Automated tests cover backend authorization, extraction fixtures, OAuth, MCP, durable jobs, local persistence, interrupted updates, and offline edit races. The owner also confirmed production sign-in and reading article text/images on the physical iPhone after restarting in Airplane Mode with Wi-Fi off. **Naturally scheduled physical-device background execution, TestFlight, and ChatGPT/Claude connections are not yet verified.** See [validation](docs/VALIDATION.md).

## Local development

Prerequisites: Node 22+, Xcode with the iOS SDK, and Python 3 only if regenerating the project. Docker is optional: local development and tests use embedded PostgreSQL (PGlite), while production uses PostgreSQL through `pg`.

```sh
cd backend
npm ci
cp .env.example .env
# Choose a local-only password in .env.
npm run build
node --env-file=.env dist/main.js
```

Development authentication runs only on loopback and refuses production mode. It is a standalone local test account, not your Supabase dashboard login. State persists in `backend/.local`, which Git ignores. Open `ios/OfflineReader.xcodeproj`, select the `OfflineReader` scheme, choose your Apple development team, and run.

For a simulator, use `http://127.0.0.1:8787` and the development email/password configured in `.env`. For a physical iPhone, use the deployed HTTPS backend; the development server intentionally does not expose password authentication over your LAN. Release builds require HTTPS.

```sh
cd backend
npm run check
npm test
npm run build
cd ../ios/ReaderCore
swift test
```

Unsigned device compilation from the repository root:

```sh
xcodebuild -project ios/OfflineReader.xcodeproj -scheme OfflineReader \
  -destination 'generic/platform=iOS' -derivedDataPath work/DerivedData \
  CODE_SIGNING_ALLOWED=NO build
```

Unsigned compilation is a build check. To run the simulator and exercise Keychain session storage, build normally in Xcode, or use ad-hoc simulator signing:

```sh
xcodebuild -project ios/OfflineReader.xcodeproj -scheme OfflineReader \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath work/SimulatorDerivedData ARCHS="$(uname -m)" \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES build
```

## Deployment and integration

- [Supabase and Northflank Free setup](docs/DEPLOYMENT.md)
- [HTTP, Telegram assistant, ChatGPT and Claude](docs/INTEGRATIONS.md)
- [Framework-neutral agent adapter handoff](docs/AGENT_ADAPTER.md)
- [Architecture and tradeoffs](docs/ARCHITECTURE.md)
- [Validation and device acceptance checklist](docs/VALIDATION.md)

After creating your confirmed Supabase application user, run the backend acceptance check from the repository root:

```sh
node scripts/verify-backend.mjs
```

It prompts for your app password without echoing or storing it, saves a demonstration brief through MCP and a public article, verifies file hashes and duplicate retries, then checks agent restrictions and revocation. It retains the two demonstration items for phone testing and revokes its temporary credential/session. It never needs database or Supabase service keys. Optional `READER_URL`, `READER_EMAIL`, and `READER_ARTICLE_URL` environment values select another backend, account, or public source. This command checks the server; the phone's offline behavior still requires device acceptance.

Appearance is configurable in Settings → Appearance: Light (the default), Sepia, Dark, or System. Light uses white pages; Sepia uses warm off-white pages with brown text. Both apply to existing cached articles and briefs. Sepia ships in the installed 0.2.0 personal release.

Update, 8 December 2026 (branch `feat/reader-typography`, not released): a Black theme (true black pages) joins the list, and the reader's Text and Theme sheet adds font, line spacing, width and justification. Changing them, or the text size, keeps the paragraph you were reading at the top of the screen.

## Import failures

Only prepared readable articles enter Library. Pending and failed submissions appear under Imports with their status and a Retry action when an original article URL is available. Missing optional images keep readable text, with warnings and placeholders. Existing records are retained; this does not retrospectively audit or delete older captures.

The HTTP/MCP status value `bookmark` is retained for compatibility but now describes a failed submission outside the normal article list. A new intentional save of the same owned failed URL retries its retained submission; repeating a known request key never silently starts another attempt. The server adds a private retry-receipt registry on startup. These changes ship in 0.2.0, with backend revision `89d28a5` deployed on Northflank Free.

Update, 13 November 2026 (on branch `fix/backend-import-fixes`, not deployed): failed imports say why in short words, such as "The site took too long to respond." or "That domain couldn't be found.", and transient failures retry after about 30 seconds, 5 minutes and 30 minutes. Pages in legacy encodings such as Shift_JIS and windows-1252 decode correctly, right-to-left articles render right to left, and archived or trashed items no longer count toward the 1,000-item library limit.

## Browser sharing

The embedded PageStash share destination accepts a webpage URL from Safari/Chrome. It displays the PageStash destination and queues the selected link before submitting. Multiple shared links require an explicit choice. Offline shares remain queued on this device and are sent when the app next has connectivity and a valid sign-in; background scheduling is controlled by iOS.

Update (13 November 2026): sharing a single link now saves it straight away, without Save or Done taps. The sheet shows the page's site, one status line ("Saved", or "Saved offline, will send later" when only this iPhone has it) and closes itself; Cancel works for a moment before anything is queued, and Retry appears if saving fails. It no longer shows the PageStash server address. If the link was only found inside shared text, the sheet shows it and saves it when you tap it.

Open the updated app once before first use. Logout clears queued shares. After re-signing in, old queued links require explicit Retry with the same account/destination; installed readable content is retained. Submitted/prepared status is separate from verified offline availability. Reader 0.2.0 is installed and launched on the personal iPhone; the owner confirmed Sepia and browser share submission work. Naturally scheduled background delivery remains unverified.

## Background behavior

The server worker wakes immediately after a save, polls once per minute when idle for crash/retry recovery, and removes expired credentials/download grants hourly. One import runs at a time; small batches yield between cycles. This avoids constant database housekeeping for the single-user beta.

The app requests another refresh opportunity after 30 minutes. **That is an earliest opportunity, not an exact schedule.** iOS controls execution. Background refresh queries the library and hands downloads to native background `URLSession`; content is verified before becoming readable. Foreground and manual refresh use the same pipeline.

Unread, unarchived items download automatically, Wi-Fi by default, within a configurable device storage limit. Manually removing a download pauses automatic downloading for that item until you request it again. Downloads retry on subsequent refreshes; a partial attempt never destroys an existing readable copy. Missing source images are clearly labelled.

**Update (13 November 2026).** When the storage limit is reached, the app first removes downloads of articles in Trash, then of archived and finished articles (oldest saved first), but only when that lets a waiting file fit. It never removes the article you're reading, one behind an Undo, or one you downloaded by hand with Download Now (until you archive it again, mark it Done or remove its download). Removed articles stay in the library and download again if moved back to the Library unfinished; Remove Download still pauses an article. Articles that still don't fit say "Storage full", with a way to Settings, which also has **Remove Downloads of Archived and Finished Articles**. The reader shows time left and a progress bar, and its menu and the Library's context menu offer Share Link, Copy Link and Open Original. Search matches the start of words and can search Library, Archive or All.

Going Home or locking the phone leaves Reader eligible for refresh. Swiping it away generally blocks background relaunch and cancels native transfers until Reader is opened again. Do not swipe the app away while evaluating automatic refresh. Test Low Power Mode and Background App Refresh settings on your actual phone. Paid developer membership makes distribution easier; it does not change iOS scheduling.

Build 4 records bounded local scheduling, wake, sync and verified-download diagnostics for troubleshooting. It retains no article text, URLs, item/account IDs, credentials or raw error messages. A controlled physical-device test passed; naturally scheduled delivery is still unverified. See [device investigation](docs/VALIDATION.md#background-refresh-investigation-13-october-2026).

**Update (3 December 2026).** With Apple Intelligence, PageStash can also write notes while the iPhone charges, usually overnight: iOS runs a background processing task that writes on-device notes for downloaded, unfinished Library articles that don't have one, newest first, saving each as it completes. **Settings → Notes While Charging** turns it off and shows the last run (when, how many notes, why it stopped). iOS decides whether and when it runs. **Prepare for Offline** (Library menu and Settings) downloads unread articles and writes their missing notes; on iOS 26 it keeps going in the background with progress and Cancel shown by iOS, and on earlier versions it runs only while PageStash is open. Neither uses Private Cloud Compute. Neither has run on a physical device yet.

## Siri, Shortcuts and Spotlight

Saved articles are App Intents entities, so Siri, the Shortcuts app and Spotlight can name them. Besides **Continue Reading** and **Save Link**, there are **Open Article**, **What to Read Next** (an unread Library article: one already downloaded first, then one not started, newest first), **Get Reading Context** (reads the saved, AI-generated note for any account whose iPhone can write one, or that has one saved; it never asks for a new one) and **Mark Done Reading** (the reader's Done Reading, with the same Undo in the Library). Get Reading Context and Mark Done Reading use the article open in the reader when none is named and the app is on screen; if the reader was left open in the background, Mark Done Reading names the article and asks first (iOS 18 and later; on iOS 17 it asks which article). Those two, What to Read Next and Save Link need the iPhone unlocked. Everything reads the library on this iPhone; nothing new leaves it.

Update, 3 December 2026: the Continue Reading widget has **Done** (marks the article it shows done reading, in the background, with the same Undo; it says **Archive** for an article not yet started) and **Next** (shows the next Up Next article). With nothing in progress it shows the top of Up Next, and with an empty Library a tap opens the Save sheet. An **Up Next** widget lists the next articles; the Lock Screen gets a progress circle and a one-line count. On iOS 18 and later, Control Center, the Lock Screen and the Action button can use **Continue Reading** and **Save Link from Clipboard** (iOS asks before PageStash reads the clipboard; without a link the Save sheet opens).

The reader advertises the open article as the current activity on every iOS version. From iOS 18.2 that activity also carries the article's entity identifier, so Siri can resolve "this article", and on iOS 18 and later the Spotlight items are associated with their entities. Spotlight indexes each article's title, source, author and link and, once it is downloaded, the first 4,000 characters of its text, which Apple Intelligence can use to find an article from a description and answer questions about it. The index is the system's, on this iPhone. Indexing is incremental: a reload re-indexes only new, changed or removed articles. Opening an article, Done Reading and saving a link in the app are donated to the system as the matching intents, so Siri can suggest them; an article that is deleted or moved to Trash takes its donations with it, and signing out removes them all.

As of 12 November 2026 the app builds with Xcode 27.2 (iOS 27.2 SDK). Built that way, iOS 27 adds a **Search Library** action that adopts Apple's `system.searchInApp` schema, so the new Siri can show Library search results for a request like "search PageStash for sleep" without a set phrase. The reader and Library rows also name the article they show (iOS 18.4 and later), so Siri can tell which article is on screen. Builds with the Xcode 16.4 used in CI leave these out and keep everything above. All of this compiles and its App Intents metadata is generated; how Siri phrases and resolves it on a device is not yet tested.

Update, 3 December 2026 (branch `feat/intents-upgrade`, not released): new Shortcuts actions **Get Article Text** (a downloaded article's text), **Get Unread Articles** (unfinished Library articles, newest or shortest first, optionally only a collection, a Reading Context topic, or at most a number of minutes, and at most a number of articles), **Archive Article**, **Move to Library** and **Add Article to Collection**. Shortcuts' **Find Articles** can now filter by title, source, reading time, collection, topic, Archived and Done Reading, and sort by title, date saved or reading time; Get Details of Article also offers percent read and date saved. An article passed to another app (for example "Add to Note" or "Send Message") arrives as text: title, source, link, the Reading Context summary when one is saved (labelled AI-generated) and the downloaded text; actions that want a link get its link. On iOS 26 and later, Mark Done Reading and Archive Article can be undone where Shortcuts or Siri offers Undo. All of them need the iPhone unlocked. They are not App Shortcuts (no new Siri phrases); Siri runs them inside a shortcut you build. Not yet tried on a device.

### Listen (3 December 2026, branch `feat/listen`, not released)

The reader's bottom bar has a **Listen** button (headphones). It reads the downloaded article aloud with the iPhone's own voices, fully offline, starting from the first line on screen (or from the beginning when the reader is at the end). While listening, a small player above the bottom bar offers previous and next sentence, play/pause, speed (0.8× to 2×), voice and stop; the reader highlights the spoken sentence (iOS 17.2 and later) and scrolls to keep it in view, pausing that for a few seconds after you scroll yourself. Reading progress and "min left" follow listening. Playback continues when the reader is closed, the app is in the background or the iPhone is locked; the Library then shows a **Now Listening** row that reopens the article. Lock Screen, Control Center and CarPlay show the article's title and site with play/pause, 15-second skips, scrubbing and speed. At the end, listening stops and the article counts as read to the end, as when scrolling to the end; it is not archived. The voice is the best installed one for the article's language (Premium, then Enhanced, then standard); others can be chosen per language. PageStash can't download voices: if only standard voices are installed, the voice picker points to Settings > Accessibility > Spoken Content > Voices. A **Listen to Article** action (Siri, Shortcuts; needs the iPhone unlocked) reads a named article, or continues what was playing, the article being read or the next downloaded unread one. Locked-screen playback, the Lock Screen and CarPlay controls are not yet tested on a device.

Update, 8 December 2026 (branch `feat/listen-queue`, not released): Listen now plays a queue. Starting an article queues the downloaded articles of Up Next (in the Up Next widget's order) after it, and when an article ends the next one starts where you left it. Next and previous track (on headphones and in CarPlay, and on the Lock Screen and in Control Center where iOS shows track buttons rather than the 15-second skips) move between articles; the skips and scrubbing still move within the article. Next or previous while paused starts the new article playing. The Library's Now Listening row gains a **Next Article** button, and a reader showing a different article than the one playing shows the same row above its bottom bar. An article that can't be read aloud is skipped without an alert. Settings > Listening > **Archive When Finished** (off by default) archives an article Listen reads to the end. A **sleep timer** (moon button in the listening controls) pauses after 15, 30, 45 or 60 minutes of listening, fading out over the last ten seconds, or stops at the end of the article. None of this has been heard on a device yet.

### Translate (3 December 2026, branch `feat/translate`, not released)

On iOS 18 and later, the reader's **…** menu offers **Translate to** your iPhone's first language when the article is in a different language and Apple supports the pair. Apple's Translation framework translates it on this iPhone; the first time for a language pair, iOS asks to download the languages (this needs a connection once; afterwards translating works offline). Paragraphs fill in as they are translated, and the banner above the bottom bar shows progress with **Cancel**, then "Translated from French by Apple on this iPhone" with **Show Original**, which restores the original at once. Translations are saved on this iPhone per article version and language and removed with the article's download, so reopening and translating again is instant and offline. Headings, paragraphs, list items, quotes, captions and table cells are translated; code is not, and the article's title, author and source line stay in the original. Links and bold or italic text inside a translated paragraph are not kept (images are); Show Original brings them back. Listen keeps reading the original text, and the page doesn't highlight the spoken sentence while the translation shows. Search, Spotlight, Reading Context and questions use the original. The Reading Context sheet has its own **Translate** button for the summary, key points and one-line gist (not saved). Not yet tried on a device: the iOS 27.2 simulator reports every language pair as unsupported.

Update after review, 3 December 2026 (same branch): code blocks, and paragraphs that are mostly inline code, stay untranslated; inline code inside an otherwise translated paragraph is translated as text. Line breaks inside a paragraph are kept. With the iPhone set to a regional language (for example English (Singapore)), Translate now also checks the language alone. If the article reloads while translated, it shows the original again and Translate re-applies the translation at once. The Reading Context **Translate** button now appears (before this fix it never did).

Update, 8 December 2026 (branch `feat/cited-passage-translation`, not released): the reader's **…** menu has **Translation Options** with **Translate Into**, a list of the languages Apple can translate into (the default is still your iPhone's first language; the choice is remembered, and also applies to the Reading Context sheet's Translate), and **Bilingual View**, which shows each translation under its original paragraph instead of in its place. On iOS 26.4 and later, paragraphs with links, bold or italic are sent to Apple's translation with their formatting, and the links and emphasis that come back are kept in the translated paragraph; elsewhere, or if Apple returns none, the translated paragraph is plain text as before. Not yet tried on a device: the simulator reports every language pair as unsupported, so no translation has run.

### Reader tools (8 December 2026, branch `feat/reader-tools`, not released)

The reader's **…** menu has **Find in Article**, which shows the system find bar. Tapping an article image opens it full screen: pinch or double-tap to zoom, **Share Image**, and VoiceOver reads its alt text (images inside links follow the link). Web links open in an in-app browser over the reader instead of Safari; holding a link still offers **Save to PageStash**, and other links (mail, phone) do nothing. **Keep Screen On** in Settings (on by default) stops the iPhone dimming or locking while an article is open, or while Listen plays with PageStash on screen. At the end of an article, a **Next Article** card under Done Reading opens the next Up Next article (the same choice as the Up Next widget); it doesn't archive the current one. Not yet tried on a device.

### Highlights and notes (8 December 2026, branch `feat/highlights`, not released)

Select text in a downloaded article and the selection menu offers **Highlight** and **Add Note**. Highlights are drawn in yellow in the article (iOS 17.2 and later); a highlight that overlaps or touches an existing one joins it, keeping both notes. Tapping a highlight offers **Copy**, **Add Note** or **Edit Note**, and **Remove** (Undo puts it back). The reader's **…** menu has **Highlights and Notes**: a sheet with a note on the whole article, the highlights in reading order with their notes (tap one to jump to it; swipe or hold for Copy, note and Remove), and **Export as Markdown**, which shares a `.md` file (title, source link, saved date, the article note, and each highlight as a blockquote followed by its note) to Files, Obsidian or any other app. The article note and highlights sit between `<!-- pagestash:highlights -->` and `<!-- /pagestash:highlights -->` so a later sync can replace just that part; PageStash does not yet write over a file you already exported. Highlights are found again by their text and the words around them, so they survive re-downloading or re-preparing the article and any text-size or theme change; one whose passage is no longer in the article stays in the list, marked "Not found in this version of the article". Everything stays on this iPhone: highlights and notes are not synced, and they are deleted with the article (not when only its download is removed). While a translation shows, Highlight isn't offered. On iOS 17.0 and 17.1, highlights are saved, listed, exported and jumped to, but not drawn in the article. Not yet tried on a device or in the simulator by hand: the selection menu items and the tap menu.

## Scope

This is a personal beta with one allowed production email, designed with account ownership throughout. The only AI is [reading context](#reading-context): written on the iPhone by Apple's on-device model where Apple Intelligence is available, and by the server only as the owner-gated fallback; nothing else on the backend calls a model, and imports never do. There are no public feeds, PDF/EPUB imports or paywall bypassing. The initial Markdown renderer supports headings, paragraphs, bold, fenced code, and links; advanced Markdown formatting and embedded images are deliberately deferred. The app does not promise a freshness deadline.

## Library UI (issue 1)

The Library UI replaces Inbox/Offline/Archived tabs with one Library and a secondary Archive destination. Done reading marks read and archives with Undo, while preserving installed files and the device reading position. It trims reader actions and moves connection/account management into secondary settings screens. See [implementation validation](docs/VALIDATION.md#issue-1-library-and-completion-8-october-2026); this UI ships in the installed 0.2.0 personal release.

## Reading context

Under each article's title, **Reading Context** opens an AI-written note on the article: a short summary, its key points, and how it relates to the articles you've marked Done (what it builds on, what you've already read, and what's new). The same sheet has **Ask About This Article**, a short question-and-answer grounded in the article's text. Everything is labelled AI-generated and may be wrong.

**On the iPhone (primary).** On iPhones with Apple Intelligence (iOS 26 or later), Apple's built-in on-device model writes the note for any signed-in account. It is free, works offline, and nothing is sent anywhere: the inputs are the downloaded article's text and the titles, sites and short openings of your finished articles, all read from the local library. PageStash writes notes quietly ahead of time, so they're usually ready before you tap: for the article you open, and for up to three of the newest unread downloaded articles per visit while the app is open, one at a time. It pauses while a Reading Context sheet is open or the app is in the background, and skips Low Power Mode. Opening the sheet writes a missing note at once, with progress for long articles, and you can keep reading or cancel. **Regenerate** rewrites it on the device; a note says when you've finished more articles since. Questions are answered only from the passages of the article that best match them; when the article doesn't cover something, the answer says so.

The on-device model is small: a 4,096-token window shared by the prompt and the answer, documented by Apple and read from the model where the SDK allows. So long articles are summarized in parts and then combined, very long ones from evenly spaced parts (the note says so). Only the most relevant few dozen finished articles are listed, not all of them. On iOS 26.4 and later, PageStash sizes the parts with the model's own token count; otherwise it uses a cautious estimate. On 12 November 2026 none of this had yet run against the real model: the development Mac (macOS 27.2.1) still had Apple's model downloading. Prompts, part sizes and output quality are therefore untested. Apple's safety guardrails sometimes decline a topic, and some languages aren't supported; the sheet says which. When Apple Intelligence is off, still downloading, or the device language isn't supported, the sheet explains what to do. On iPhones that can't run it, or on iOS 17 and 18, the on-device feature isn't offered.

**Apple's Private Cloud Compute for long articles (optional, off by default).** On iOS 27, **Settings → Reading Context → Use Apple's Private Cloud for Long Articles** lets Apple's larger Private Cloud Compute model (a 32K-token window) handle long articles: ones the iPhone would otherwise summarize in parts. It reads them whole in one pass, and answers questions about them from many more passages. When it's on, a long article's text and the titles, sites and openings of your finished articles are sent to Apple's Private Cloud Compute servers. That happens only when you open Reading Context or ask a question, never during quiet pre-generation. Apple says the servers use the data only for that request and don't keep it. Short articles always stay on the iPhone. So does everything when you're offline, when Private Cloud Compute isn't available, or when Apple's daily per-person limit (tied to your iCloud account) is used up. In those cases the note is written on the iPhone in parts, and the sheet says why. Every note and answer says where it was written; notes are labelled `apple-on-device` or `apple-private-cloud`. The setting is off by default because it sends your reading off the device, and Reading Context was introduced as never sending anything anywhere. Using it needs Apple's managed Private Cloud Compute entitlement, which this app doesn't have yet. Until the owner obtains it, the switch is disabled and says "Not available in this version of PageStash yet". The steps are in [architecture](docs/ARCHITECTURE.md#apples-private-cloud-compute-optional-long-articles). No Private Cloud Compute call has been tested yet.

**Update, 3 December 2026: structured notes, topics and a one-line summary.** On-device and Private Cloud Compute notes are now generated as structured fields (Apple's guided generation) instead of parsed text, and the sheet fills in as the note is written. Each new note also suggests two to four short topics, shown as chips in the sheet. Tap one to remove it from that article; it stays removed when the note is rewritten. Topics are stored only on this iPhone, can be searched in the Library's search, and **Topics** in the Library's filter menu lists them with counts and shows only the articles with the chosen one. Library rows show one line from the note under the title: the note's "why read this" sentence, or the first sentence of an older or server note's summary. It's left out at accessibility text sizes and can be turned off with **Settings → Reading Context → One-Line Summaries in Library** (on by default). The Private Cloud switch is now under its own **Apple's Private Cloud** heading in Settings. None of this has run against Apple's real model yet (see [validation](docs/VALIDATION.md)).

**Update, 3 December 2026: Ask Your Library.** On iPhones that support Apple Intelligence, **Ask Your Library** in the Library's **…** menu opens a sheet where you can ask a question across all your saved articles. Apple's on-device model answers in a few sentences from passages of the few articles that match best (found with the Library's own text search and your notes' topics and one-line summaries), and lists the articles it cited under **Sources**; tap one to open it. Follow-up questions keep the last few questions and answers as context. An answer that cites none of your articles says so, and when nothing matches you're told rather than given a guess. Answers use only your saved articles on this iPhone and nothing is sent anywhere; Private Cloud Compute is never used for this. Only downloaded articles' text is searched; for others the title and note are used. On iOS 27, when the text search finds nothing convincing, the model also searches PageStash's Spotlight entries by meaning (Apple's Spotlight search tool) before answering. The same is available to Siri and Shortcuts as **Ask PageStash** ("Ask PageStash"), which needs the iPhone unlocked. None of this has run against Apple's real model yet (see [validation](docs/VALIDATION.md)).

**Update, 8 December 2026 (branch `feat/cited-passage-translation`, not released): sources open at the passage.** Each source under an Ask Your Library answer shows the passage of that article closest to the answer, and tapping it opens the article scrolled to that passage, which is briefly highlighted in blue. If the passage can't be found in the article (or the source was only its note), the article opens where you left off, with a note saying so when the passage was looked for. Not yet tried with Apple's real model.

**On the server (owner fallback).** For the owner's account (plus any account granted `reading_context` in `account_entitlements`, which is where a future paid tier would plug in), the server can still write notes with a paid OpenRouter model in the background soon after an article is saved, and they sync with the library. The phone shows a server note when it has no on-device note for the article or can't run the model; an on-device note for the same content is never replaced by a synced server note. Server notes send the article's text and the titles, sites and short openings of your finished articles to OpenRouter, restricted to providers that don't retain or train on prompts. It is off for everyone until `OPENROUTER_API_KEY` is set. Generations are capped per account per UTC day: background notes at `READING_CONTEXT_BACKGROUND_DAILY_LIMIT` (default 300), and ones you ask for at `READING_CONTEXT_DAILY_LIMIT` (default 30). Once the owner's devices write notes locally, the server's background worker can be turned off with `READING_CONTEXT_BACKGROUND_DAILY_LIMIT=0`; that is the owner's decision. See [architecture](docs/ARCHITECTURE.md#reading-context) and [deployment](docs/DEPLOYMENT.md).
