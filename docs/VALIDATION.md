# Validation record

Build date: 6 October 2026. This record separates completed checks from required live/device acceptance. A passing local test is not evidence of iOS scheduling or host compatibility.

## Completed locally

- TypeScript type-check and backend build.
- Native iOS unsigned Debug and Release compilation against Xcode 26.3 / iOS 26.2 SDK, including the bundled privacy manifest and Release HTTPS enforcement.
- Backend PostgreSQL tests: private and mapped IP blocking, sanitization, article/image extraction fixtures, brief import, idempotency, account isolation, restricted credentials, OAuth PKCE/consent/code replay/refresh/revocation, MCP discovery/tool execution/auth challenge, and expired worker lease recovery.
- SQLite tests on macOS: text/image persistence across storage reopen; corrupt downloads rejected; old content retained during incomplete replacement; pending edit acknowledgement race; tombstones reject late downloads; download removal retains bookmarks and pauses auto-download; unsafe filenames rejected.
- Dependency audit after upgrading the image processor: no known vulnerabilities reported at that check.
- Live public extraction smoke check: Wikipedia's “Airplane mode” article captured six images with no missing-image warnings. This verifies real network extraction, not iPhone offline behavior.
- 10 backend tests and 6 Swift storage tests passed. The backend tests include account deletion of referenced and orphaned files.
- Complete live local HTTP smoke passed: sign-in → restricted assistant credential → asynchronous brief import → hash-verified download → reading/collection edit sync. No real account credentials were used.
- GitHub CI passed independently on Linux (backend tests/build/audit) and macOS (Swift storage tests and unsigned iPhone compilation): https://github.com/akhilvuputuri/offline-reader/actions/runs/37459427884

## Provisioning progress

- Private repository created and initial implementation pushed to `akhilvuputuri/offline-reader`.
- User created a healthy Supabase Free project in Tokyo. The original Singapore suggestion is optional; the existing Tokyo project can serve this personal beta.
- Empty private `articles` bucket created with no public access policies.
- User signed into Render. Its GitHub connection requires explicit approval for repository access before deployment can proceed.
- No Render paid service has been provisioned. No Supabase secrets have been transferred to Render or committed to Git.
- No iPhone is connected and no local code-signing identity is present. A simulator runtime is also absent; available disk space is insufficient to casually install a large runtime. The next device acceptance should use the physical iPhone.

### Update: 7 October 2026

- User selected **Northflank Free** for the server, keeping Supabase. The paid Render service draft remains unsubmitted.
- Server worker now wakes on new saves/retries, checks idle queues every minute, and performs expiry cleanup hourly. Added tests for immediate wake-up, a save racing with an empty claim, non-overlapping execution, outage retry, and shutdown.
- Local backend type-check/build and all 13 backend tests passed after the worker change. Native storage code was unchanged.
- Northflank account sign-in, free project/resource limits, repository authorization, runtime secret setup and live deployment remain pending verification.

### Northflank configuration progress

- Free team and `offline-reader` project created in US Central. Free region choices were US Central and London; Asian regions require a paid plan.
- User completed Northflank's required card verification. The project remains on Developer Sandbox.
- GitHub installation is verified as **Only select repositories**, with exactly `akhilvuputuri/offline-reader` selected.
- `reader-api` combined-service draft uses `/backend/Dockerfile`, `/backend` context, one `nf-compute-20` replica (0.2 shared vCPU / 512 MB), manual builds, public HTTP port 8787 and a `/health` readiness probe.
- Approved API keys are populated in the draft's runtime environment, with the TLS session-pooler URI template. No secret values were written to Git or deliverable files.
- Added a separate `DATABASE_PASSWORD` runtime option to safely encode reserved characters into Supabase's URI template. Type-check, build and all 16 backend tests passed.
- User entered the database password and created the free service. The first container build passed but startup failed because Node did not trust Supabase's database CA. Added the official public CA via `NODE_EXTRA_CA_CERTS`, preserving `sslmode=verify-full`; independently verified the pooler's certificate and hostname without credentials.

### Live deployment: 7 October 2026

- Northflank build `eloquent-spirit-8458` deployed commit `f635e40`. One `nf-compute-20` instance is running on the Free team with its HTTP readiness probe passing (200) and zero restarts for the corrected deployment.
- HTTPS origin: `https://p01--reader-api--2sn8tjhm47hb.code.run`.
- `GET /health` returned 200 and `{"ok":true}`, verifying the production PostgreSQL connection and completed startup migrations.
- Anonymous `GET /v1/library` returned 401. OAuth protected-resource discovery returned 200 with the deployed origin; MCP initialize returned 200 and the expected server capabilities.
- GitHub CI passed for the deployed commit: https://github.com/akhilvuputuri/offline-reader/actions/runs/37563016494.
- Personal Supabase application-user creation remains a human handoff. Authenticated ingestion, private asset upload/download and restart recovery on this host remain unverified.

### Additional acceptance work: 7 October 2026

- The end-to-end verification script caught bodyless DELETE requests incorrectly carrying a JSON content type in the iPhone client. Fixed the client request headers; malformed client requests now retain their proper 4xx status instead of appearing as server failures.
- Added a regression covering HTTP credential revocation, session logout, expired download capabilities and retained library items. All 17 backend tests pass.
- `scripts/verify-backend.mjs` passed against an isolated local backend: an MCP-created brief, a public article with six images, eight size/hash-verified files, idempotent retries, agent library rejection and revoked-agent rejection. This is real extraction and local storage, not a Supabase production ingestion test.
- iOS Debug simulator compilation passed after aligning the app's active architecture with its Swift package. An iOS 26.3 simulator runtime is now installed; no new runtime download was needed.
- Final unsigned Release device compilation also passed. Installed and launched the Debug build on the existing iPhone 17 Pro simulator; launch returned a running process, but visual rendering/sign-in remain unverified while the Mac is locked.
- Cellular changes now cancel/requeue requests under the new policy without discarding verified files. Download enqueue operations are serialized, late failures from an old login are ignored, and article version changes restore the saved reading position.
- The deployed origin is prefilled on login. Settings displays its MCP endpoint even without existing connections, with account controls in their own section.
- UI interaction remains blocked while the Mac is locked. No physical iPhone is connected and no local signing identity is available at this check.
- Redeployed commit `4cc6e36` to Northflank Free. The new instance is Running (1/1); live health returned 200, anonymous library access 401, and an empty JSON DELETE request 400. Independent CI passed: https://github.com/akhilvuputuri/offline-reader/actions/runs/37565183768.
- Added simulator compilation to CI; the exact command passes locally without requiring a simulator runtime on the CI runner.

### Offline sync verification: 7 October 2026

- Fixed a manual-download race: full-manifest requests now follow an active incremental sync rather than incorrectly treating it as sufficient. Concurrent retries share that follow-up refresh instead of duplicating it.
- Sync cancellation is isolated by run identity, so a cancelled old login cannot clear a newer login's sync. Added generation/cancellation checks after edit uploads and download enqueueing before acknowledging edits or updating the last-sync state.
- All 14 Swift tests pass. New cases cover coordinated full/incremental syncs, cancellation across logins, recovery after failure, same-size hash corruption, stale-version downloads, sync-page transaction rollback, and offline edits/download pauses surviving a restart.
- Unsigned Release iPhone and Debug simulator builds pass after this change. Backend code and deployment are unchanged.

### Interactive simulator acceptance: 7 October 2026

- The Mac became available for UI interaction. Used an isolated loopback backend and a synthetic development account, with no Supabase service keys or real app password.
- The unsigned simulator initially failed to save its session in Keychain. Rebuilt with normal ad-hoc simulator signing; login and session persistence then passed. Keychain storage was preserved rather than bypassed.
- Submitted Wikipedia's Airplane mode URL through the app. The backend captured six images; the app reached Available offline and rendered text/images. Larger text worked.
- Stopped the loopback backend and confirmed its health endpoint was unreachable. Restarted the app; the library, cached article, images and reading position remained usable. This is a simulator cache/restart check, not physical iPhone airplane-mode or naturally scheduled background execution.
- Body-text search matched handheld; a nonsense query returned no matches. Offline collection and archive edits survived another restart, then reached the local backend with the reading-position edit after reconnection/manual refresh.
- Saved an agent brief through authenticated MCP. It appeared as AGENT BRIEF in the app, rendered as AGENT-CREATED BRIEF with its source reference, and reached Available offline.
- Removing the article download retained the bookmark and displayed Not downloaded. Explicit Download now restored all assets and Available offline.
- Foreground refresh now restarts its shorter import-polling loop immediately when a save introduces pending imports. Updated Xcode-generated scheme metadata and documented simulator signing.
- Apple Account sign-in is now visible in Xcode. No physical iPhone or valid development signing identity was detected; Xcode's empty certificate panel currently shows disabled creation entries. Supabase application-user creation is still pending.
- Apple Developer portal confirms active individual membership and accepted developer agreements. Registered the explicit App ID `com.akhilvuputuri.offlinereader` under team `U44PG44XMJ`; configured that team in the Xcode project and its generator. No additional capabilities were enabled beyond Apple's default App ID settings.
- App Store Connect's apps page displays its navigation but fails to load its Apple-hosted preflight module. Its private app record has not yet been created. No build has been uploaded or submitted for review.
- A later Xcode refresh shows the Mac's Apple Development certificate. Signing-identity metadata checked outside the shell sandbox confirms one valid identity. No private keys were exported. A physical iPhone is still not connected, so device provisioning/installation remain pending.
- Independent CI passed for the simulator acceptance/polling/team configuration commit: https://github.com/akhilvuputuri/offline-reader/actions/runs/37619218742.

### Signed iPhone installation: 7 October 2026

- The iPhone 17 running iOS 27 reports Developer Mode enabled and development services available.
- Xcode registered/provisioned the connected device for the existing app ID. A device-targeted Debug build failed in asset-catalog thinning for iOS 27 with Xcode 26.3; a generic iOS Release build succeeded with the Apple Development identity and device provisioning profile.
- `devicectl` confirmed successful installation of `com.akhilvuputuri.offlinereader` and successful foreground launch on the physical iPhone.
- The installed Release bundle uses the production HTTPS backend, includes the `fetch` background mode, and disallows arbitrary HTTP. The production health endpoint returned 200.
- Production app-user creation/sign-in and physical offline/background acceptance remain pending. Installation/launch success does not establish those behaviors.

### Owner acceptance and appearance: 7–8 October 2026

- The owner reported successful production sign-in and confirmed an article's text and images remained readable on the physical iPhone after enabling Airplane Mode, disabling Wi-Fi, and closing/reopening the app. This is owner-reported device acceptance, not an instrumented device-screen capture.
- Added a persistent Light/Dark/System appearance preference. Light is the default and explicitly uses a white reading background. Styles are applied by the native reader at display time, so existing cached HTML does not require downloading again.
- Signed Release and simulator builds pass. The theme update was successfully installed and launched on the physical iPhone.
- Interactive simulator checks switched the same previously downloaded brief to Dark and back to Light. Both native controls and cached HTML followed the preference; Light rendered black text on a white background. System is also offered in the picker.
- Published a host-neutral MCP/HTTP adapter contract for another implementing agent. Chief Agent was not changed or connected by this task. Live MCP discovery still exposes exactly the three documented save/status tools.

### Pending phone release: Sepia, 8 October 2026

- Added Sepia to the appearance picker, using warm off-white pages, dark brown text and brown links. The reader header and navigation background match the page.
- Release and simulator builds passed. Visually verified the new option on a previously downloaded brief in the simulator.
- Per the owner's request, this update has **not** been installed on the physical iPhone; it is reserved for the next release. The phone retains its Light/Dark/System build.

### Issue 1: library and completion, 8 October 2026

- One Library replaces the Inbox/Offline/Archived segmented navigation; Archive is reachable through Library options. Device download icons distinguish preparing, missing, partial and verified available-offline content.
- Done reading archives and marks read, returns to the library and offers persisted Undo. Archive/restore retain installed assets. Text size is one control; download actions depend on state; connection/account management have secondary settings screens.
- All 22 local Swift storage/sync tests passed, including eight new restart/position/asset-retention, synced Undo, stale Undo, repeated Done, collection-edit and old-acknowledgement cases. Swift syntax and changed-file formatting checks passed.
- An initial local Swift build failed when the Mac ran out of space. Only task-generated build/archive files were removed; the isolated no-index rebuild passed. Full native device/simulator compilation is delegated to existing macOS CI.
- The debug-only `--preview-library` mode creates a new synthetic store, skips Keychain access and all API calls, and schedules no refresh. CI provides a separate preview bundle identifier for safe visual review. Release builds cannot activate this fixture mode.
- Hosted push and PR checks passed on `d5d82e7`, including backend tests/audit, all 22 storage/sync tests, unsigned iPhone and simulator compilation, and the isolated preview build. Interactive iPhone 17 Pro / iOS 26.3 simulator validation passed: Library → options → Archive takes two taps; Done returns to Library with Undo; Undo restores the cached article and its reading progress; reopening/returning retains that position; Archive restoration returns an item to Library. Downloaded, text-only and preparing indicators were visually checked, and the fully downloaded reader offers no redundant Download/Retry action. The screenshots below contain synthetic data only. The physical iPhone is unavailable; no phone installation, live library edit or backend deployment was performed. Server/MCP contracts, refresh scheduling and the separately tracked title/theme/import-policy issues are unchanged.

![Synthetic Library preview](images/library-preview.png)

![Synthetic Done reading and Undo](images/done-reading-undo.png)

### Issue 2: scrolling article metadata, 8 October 2026

- Cached article title, author, source, offline status and warnings are inserted as text into one header inside the existing WKWebView document. No competing native scroll view wraps cached content; the no-download screen has its own single native ScrollView.
- Exact duplicate leading title headings are removed. Metadata uses JSON and textContent; source links require HTTP(S). Publisher scripts remain disabled and cached files stay immutable.
- Header height is excluded from saved article progress. Presentation/font/theme updates restore the relative body position after styling, with generation checks against stale callbacks.
- All 26 local storage/sync/progress tests pass, including four new header/position geometry cases. Swift syntax, formatting and whitespace checks pass.
- Interactive synthetic simulator checks showed the long title once at the top, then entirely off-screen while scrolling. A quick keyboard-scroll/exit revealed a persistence race; the fix flushes the final position before exiting or finishing. Reopening returned to the same paragraph.
- Larger-text validation moved to an isolated GitHub-hosted simulator while the Mac was locked. Hosted push/PR checks passed on `56b3f96`: all 26 core tests, backend checks, device/simulator compilation, and a native WKWebView regression on iPhone 16 Pro / iOS 18.5. It verifies the scrolling header, preserved publisher text with a matching element ID, 30-point text, dark appearance and retained body progress. The passing synthetic screenshot was visually reviewed. Test launches use a disposable preview store with Keychain/API access bypassed. CI evidence: https://github.com/akhilvuputuri/offline-reader/actions/runs/37781322466.
- A later final CI run exposed an intermittent text-size restoration race: the native scroll content size could still reflect the old font after a fixed delay. Restoration now observes native layout and waits for its measured height to match the styled document. The hosted regression resizes repeatedly between 14 and 30 points. Final checks are linked from https://github.com/akhilvuputuri/offline-reader/pull/11.
- No physical phone update or backend deployment occurred. This change awaits the owner's combined app release.

![Synthetic long title before scrolling](images/scrolling-title-header.png)

![Synthetic article body after the title scrolls away](images/scrolling-title-body.png)

![Synthetic large-text dark reader in hosted validation](images/scrolling-title-large-text.png)

### Issue 3: live settings appearance, 8 October 2026

- The pre-fix hosted iPhone 16 Pro / iOS 18.5 fixture reproduced Light → Dark leaving the open Settings presentation Light: https://github.com/akhilvuputuri/offline-reader/actions/runs/37784486304.
- Theme changes now update the containing presentation's native override, including explicitly clearing it for System. Settings, Save and Text size observe the same preference without changing view identity. Sepia paper, rows, text and navigation colors also apply to native settings and the library.
- Hosted push/PR checks passed on `81c27b4`: backend checks/audit, 26 core tests, device/simulator compilation and two native presentation tests. Settings stays presented across all four choices, retains its form offset, and follows simulated device Light/Dark changes in System mode. Cached HTML backgrounds and reading position follow Light/Dark/Sepia/System. Overlapping style updates previously reset the pending article target; the fix retains it.
- Synthetic Dark/Sepia settings and Sepia Library screenshots were visually reviewed and are retained below and in the test artifact. Final PR checks also cover editing focus and label retention in the connections form. Evidence and final checks: https://github.com/akhilvuputuri/offline-reader/pull/12.
- Physical-iPhone validation remains deferred to the owner's combined app release. No phone installation, live-account modification or backend deployment was performed.

![Synthetic open Settings in Dark](images/settings-dark.png)

![Synthetic open Settings in Sepia](images/settings-sepia.png)

![Synthetic Library in Sepia](images/library-sepia.png)

### Issue 4: import acceptance and recovery, 8 October 2026

- Failed/preparing submissions are retained in secondary Imports with a bounded explanation and Retry for article URLs. Normal Library/Archive include prepared articles; previously readable copies remain accessible. Source-image warnings retain readable text and report incomplete images instead of complete offline availability.
- Backend validation rejects non-success HTTP responses, known HTML-200 challenge/login/error-page signatures, unsupported content and unusable sanitized text. Empty rendered Markdown also fails. Positive fixtures retain real reporting about errors, including an ambiguous “Access denied” headline. These signatures are conservative; custom publisher barriers and older captures are not comprehensively audited.
- The additive private `save_requests` table backfills original keys and preserves recovery aliases. Initial registration/recovery and queue entries commit atomically; known-key replays do not restart a failed attempt. Concurrent fresh retries create one queue entry, preserve connection ownership and recover the original submission. No rows are reset or silently deleted. Existing MCP names/result fields/status values remain; `bookmark` is documented as a failed submission, not a readable save.
- All 25 local backend tests, TypeScript check/build and 29 Swift storage/sync/position tests pass. The Swift regressions verify history across restart, promotion of the same submission, readable image placeholders and preservation of old bytes after failed metadata/transfer updates. Hosted push/PR checks passed on `7328f0e`, including backend audit, device/simulator builds and three native presentation tests. The synthetic iPhone 16 Pro / iOS 18.5 Library/Imports screenshots below were visually reviewed. CI: https://github.com/akhilvuputuri/offline-reader/actions/runs/37796650397. Final checks: https://github.com/akhilvuputuri/offline-reader/pull/13.
- App installation, physical-iPhone acceptance and backend/schema deployment remain held for the owner's combined release. The registry is created/backfilled on the future backend startup; no production database was changed in this task.

![Synthetic Library with pending/failed import summary](images/library-import-summary.png)

![Synthetic failed import explanation and Retry](images/import-failure-retry.png)

### Issue 5: browser Share Extension, 8–9 October 2026

- Embedded `ReaderShare` receives standard URL/text providers, validates HTTP(S) links and requires a choice for ambiguous input. It displays the selected HTTPS Reader destination before Save. Typed URL loading fixed a hosted regression where standard NSURL providers initially yielded no candidate.
- One durable operation UUID is committed in a protected App Group SQLite queue before submission. Network failures/uncertain responses retain that key. Foreground/background app refresh drains eligible shares; local queue status remains visible even when library refresh fails offline. Accepted/prepared UI never claims a verified offline download.
- Shared credentials use a device-only protected Keychain item. Owner/server/credential generations and expiring claims fence parallel extension/app sends and late responses. Logout clears shared work; reauthentication requires explicit Retry for older same-owner/destination links and keeps installed content through a stable storage ID. API credentials are never forwarded through redirects.
- All 35 local Core/storage tests pass. Native hosted checks passed on `b89c583`: backend audit, device/simulator/isolated-preview compilation and seven presentation tests without skips. Four new native cases cover browser URL providers, ambiguity, offline→online same-key delivery, revocation/stale completion and legacy session compatibility. The synthetic queued/submitted screenshots were visually reviewed. CI: https://github.com/akhilvuputuri/offline-reader/actions/runs/37805745471. Final checks: https://github.com/akhilvuputuri/offline-reader/pull/14.
- Generic signed Release builds passed for the app and embedded extension, including the final implementation. Both signatures and provisioning profiles permit `group.com.akhilvuputuri.offlinereader`. No app installation, distribution, backend deployment or production library save was performed. The Mac's local interactive UI remained unavailable; real Safari/Chrome sharing on the physical iPhone and naturally scheduled background delivery remain acceptance gates for the owner's combined release.

![Synthetic browser share queued offline](images/share-queued-offline.png)

![Synthetic browser share submitted for preparation](images/share-submitted.png)

### Reader 0.2.0 shipped: 9 October 2026

- The owner authorized release of issues #1–5 plus the integrated Sepia theme; #6–9 are excluded. Release revision/tag: `89d28a54ad4df80ad6af68ab14f62727159d0e7f`, [v0.2.0](https://github.com/akhilvuputuri/offline-reader/releases/tag/v0.2.0). App and embedded Share Extension are version 0.2.0, build 2.
- Northflank Free manual build `goodly-pump-7224` deployed that exact revision. Service UI showed Running, one instance, 1/1 passing health probes and zero restarts at verification. Live `/health` returned 200 with database health true; anonymous `/v1/library` returned 401; OAuth protected-resource discovery returned 200. Startup completed the additive retry-receipt migration. No production library reset or data deletion was performed.
- Generic signed Release compilation passed. The signed feature tree is identical to the release merge tree. `devicectl` verified successful installation and foreground launch of `com.akhilvuputuri.offlinereader` on the connected, paired iPhone running iOS 27 with Developer Mode enabled. The embedded Share Extension and matching App Group entitlement/profile are included. The app was updated in place, without uninstalling it or clearing its cache.
- Integrated release checks passed: [CI](https://github.com/akhilvuputuri/offline-reader/actions/runs/37810939302), including 25 backend tests/audit, 35 Core/storage tests, seven native presentation tests and device/simulator builds. The public GitHub release contains notes/tag, not a provisioning profile or signed device binary. No TestFlight/App Store distribution was performed.
- The owner confirmed that Sepia updates and a public-article browser share submits correctly on the installed iPhone build. This is owner-reported acceptance, not an instrumented device-screen capture; a real offline-read regression of the new build remains to be confirmed. Naturally scheduled background delivery remains unverified. Installation/launch and public health do not establish those behaviors or authenticated production ingestion.

### Background refresh investigation: 13 October 2026

The owner reported that a browser submission remained unavailable offline after leaving Reader closed while online. Background App Refresh was enabled globally and for Reader. The original missed run has no scheduling/wake trace, so its cause remains unknown.

- Reader 0.2.0 was installed on the connected iPhone. Device diagnostics confirmed refresh permission available, Low Power Mode off, successful task registration and an existing pending refresh request. Live server/database health returned HTTP 200. These checks do not prove a naturally scheduled wake or successful import throughput.
- With the owner's explicit approval, a temporary developer build created one labelled synthetic brief and disabled foreground polling to isolate the background path. Apple's development simulation selector, plus a bounded 30-second UIApplication background execution window, invoked the existing BGAppRefresh handler while the app was in the background. Full sync completed in **8.451 seconds**. The synthetic text asset passed manifest verification and reached available-offline state **10.030 seconds** after the handler started; the verifier recorded UIApplication background state. The brief remains available for inspection. Its test-only local download was cleared for the repeat; no pre-existing user article/cache was reset or deleted.
- An initial simulation without the execution window started but produced neither completion nor expiry while the process appeared suspended. This attempt is inconclusive, not evidence of a server failure. A repeat fixture lookup initially lost its creation event when the bounded history rolled over; the development harness then reused the same known fixture by title/kind and creation-time bounds. No additional brief was created.
- This controlled development test verifies the phone's actual sync/download implementation against the live server when execution time is provided. It does **not** verify iOS choosing to wake Reader, a freshness deadline, or the original incident's cause. Swiping Reader away generally suppresses background relaunch until it is manually opened; an outstanding request does not override that restriction. See [Apple background limits](https://developer.apple.com/forums/thread/685525).
- The private simulation hook and foreground-polling override were removed from the normal source/build. Signed Reader **0.2.0 build 4** was installed in place and launched with normal behavior plus bounded local diagnostics. Sign-in/cache were retained. Post-restoration diagnostics showed probe inactive, successful sync, no download error and another accepted/pending refresh request. No backend deployment, interval setting or push feature changed.
- Three isolated native tests passed for bounded history, code-only errors, logout/relaunch fencing and expiry/completion races. Signed generic device builds and strict Swift formatting checks passed. The development probe, provisioning profiles, device identifiers, credentials and private library data are excluded from this repository and CI artifacts.

### Issues 30–33: design pass with Apple's HIG, 14 October 2026

Applied the `ios-design` skill's audit to the Library, reader, theme and sign-in. Visual checks used the debug-only `--preview-library` synthetic store under the separate preview bundle identifier on the iPhone 17 Pro / iOS 26.3 simulator; no real library, account or network was used.

- **Library (#30).** Archive is the leading full swipe with a success haptic. Delete is trailing, cannot be a full swipe, and asks for confirmation, because a delete tombstone cannot be undone locally. Each row has a context menu with Archive, Add to Collection, Remove Download and Delete. Rows show the title, one quiet `source · author` line (lower case, without `www.`), and only an exceptional status. The read checkmark and green offline symbol are gone; the disclosure chevron stays. The item count and sync spinner were removed. Imports moved to a row at the end of the list (identifier `Review imports` kept) and to the ⋯ menu with a count. Archive is now a pushed screen with the standard Back button. Observed: a full trailing swipe only reveals Delete; a full leading swipe in Archive moved the item to Library.
- **Dynamic Type (#31).** Row and reader titles scale (`@ScaledMetric`, same default sizes). The article body is the reader's size setting scaled by `UIFontMetrics(.body)`, so the default is unchanged (20 px) and AX5 reaches about 62 px. At accessibility sizes, headings converge toward the body and status text is not truncated. Observed at default and AX5 in Light and Sepia.
- **Contrast (#31).** Theme colours live in one `ThemeTokens` type with Increase Contrast variants; native views and the HTML read the same values (CSS custom properties). A unit test enforces at least 4.5:1 for every ink on its page and surface. Ratios (normal / Increase Contrast):
  - Light on `#ffffff`: secondary 5.23 / 9.12, link 6.15 / 9.02 (was 3.87), accent 4.65 / 6.92, warning 5.35 / 7.80, ink 17.01 / 21.00.
  - Sepia on `#f6f0e4` (row surface `#fffaf0`): secondary 5.55 / 8.36 (6.05 on rows; was about 2.5), link and accent 5.73 / 8.05, warning 4.71 / 6.87, ink 10.62 / 14.40.
  - Dark on `#111111`: secondary 6.74 / 11.21, link 8.96 / 11.80, accent 6.14 / 8.58 (the old rust accent was 4.06), warning 10.59 / 12.77, ink 16.28 / 18.88.
  Light secondary text previously used the system secondary label (about 3.4:1 on white).
- **Reader (#32).** A bottom bar holds `Aa` and Done Reading (Move to Library or Archive when finishing does not apply). Done Reading also appears at the end of the article; it uses the same flush, Undo and dismissal. `Aa` opens a sheet with a grabber, medium/large detents and the standard Close button, holding relative text size and the theme; changes apply live and kept the reading position. The ⋯ menu keeps the less frequent actions. Body text uses New York (`ui-serif`, Georgia fallback), line-height 1.6, a 36em measure, hyphenation, `text-wrap: pretty` and `dir="auto"`. The header drops "SAVED ARTICLE" and the normal "Available offline" line; agent briefs keep their label and add a short "may contain errors" note. Opening an article uses the iOS 18+ zoom transition.
- **iOS 26 conventions (#33).** Custom navigation-bar backgrounds were removed so Liquid Glass and the scroll edge effect apply. The Undo/status bar uses `safeAreaBar` on iOS 26 and sits above the bottom search field. Toolbar symbols are borderless (`ellipsis`). Settings, Imports and `Aa` use the standard Close button on iOS 26. Sign-in leads with email and password; the backend URL is under Advanced and opens automatically when none is stored.
- 13 native tests (10 existing plus 3 token/source tests), 35 Core tests and the unsigned device build pass locally.
- Synthetic screenshots from the preview build:

![Synthetic Library in Light with one exceptional status and imports at the end](images/hig-library-light.png)
![Synthetic Library in Dark](images/hig-library-dark.png)
![Synthetic Library in Sepia at the largest accessibility size](images/hig-library-ax5-sepia.png)
![Synthetic article end with Done Reading and the bottom bar](images/hig-reader-done.png)
![Synthetic Aa sheet switching the open article to Sepia](images/hig-reader-aa-sepia.png)

- Not changed, for the owner to decide: the theme still applies to the whole app and defaults to Light (#33 proposes following the system outside the reader). Not done: reading time and site names (need a backend word count and `og:site_name`), receding bars while reading, optional paging, and shake-to-undo. Not checked: VoiceOver with the screen reader running, Reduce Transparency, the smallest iPhone, and the signed-out sign-in screen.

### Reader 0.3.0 follow-ups, 14 October 2026

The items left open in the 0.3.0 design pass. Checked with the synthetic preview store on the iPhone 17 Pro / iOS 26.3 simulator; no real library or network was used.

- **Theme default (#33).** The owner chose System as the default, so the app follows the iPhone's light/dark setting until someone picks Light, Sepia or Dark. A stored choice is kept, and the theme still applies to the whole app.
- **Reading time (#30).** When an article's text is installed, the app counts its words from the plain text it already indexes for search; nothing parses HTML while the list draws. Articles downloaded before this update are counted once from the existing index. Rows show "N min" (about 230 words a minute), or "N min left" for partly read articles. Observed: "2 min left" on a 35%-read article.
- **Site names (#30).** The backend now stores Readability's `siteName` (`og:site_name`) in an additive `items.site_name` column and syncs it. The app shows it in place of the host and falls back to the host when it is missing. **Production needs a manual Northflank deploy** for new saves to carry site names; until then the app keeps showing hosts. Existing articles keep the host unless re-imported.
- **Receding bars (#32).** Bars hide when reading downward and return when scrolling up, on a tap, and near the top or end of the article. The article runs beneath the bars and is padded by their measured height, so hiding them does not move the text. Observed: the bars hid, the status bar area stayed covered with the page colour, and a tap restored the bars with the text in place. With Reduce Motion on, the bars change without animation (not tested).
- **Page by Page (#32).** An option in `Aa`. Each swipe moves one screen less one line, so the last line stays in view. Observed: one short swipe advanced a page with overlap.
- **Shake to undo.** Archive, Move to Library and Done Reading register with the window's undo manager, named after the action. Not exercised: the simulator tool cannot shake.
- **Sync progress.** Settings → Sync now and the Library's Retry show progress while a sync they started is running. Background sync still shows nothing.
- **Tests.** Added coverage for word counts (install, backfill, delete), optional `site_name` decoding, reading-time formatting, site-name preference, and position restore across a Dynamic Type change. Local results: 15 native tests, 37 Core tests and 25 backend tests pass.

### Reader 0.3.0 and 0.3.1 shipped, 14 October 2026

- [Reader 0.3.0](https://github.com/akhilvuputuri/offline-reader/releases/tag/v0.3.0) (build 5) was released from `463dc01` (PR #38). [Reader 0.3.1](https://github.com/akhilvuputuri/offline-reader/releases/tag/v0.3.1) (build 6) was released from `7877e6b` (PR #39). CI passed backend, Core, native presentation and compilation checks for both. Each PR had an independent code review before merge; no high-severity findings.
- Northflank Free manual build `different-cook-9865` deployed `7877e6b` to `reader-api`. The service showed Running, one instance, 1/1 passing health probes and zero restarts. Live `/health` returned 200, anonymous `/v1/library` returned 401, and OAuth protected-resource discovery returned 200. The additive `items.site_name` migration runs before the server listens, so a clean start with passing probes indicates it applied. The only backend change since `89d28a5` is that migration and site-name capture. No production data was reset or deleted.
- Not yet observed: a newly saved production article carrying a site name, the 0.3.x app on the physical iPhone, and TestFlight distribution.

### Closing issues 30–34 and 36, 14 October 2026

Checks used the synthetic preview store on the iPhone 17 Pro and the iPhone 16e (the smallest installed runtime, 390 pt wide; no iPhone SE runtime is installed), iOS 26.3.

- **App icon (#34, part 1).** `scripts/draw-icon.swift` drew through AppKit into a bitmap without alpha, which produced an all-black PNG. It now renders opaque RGB with CoreGraphics. `scripts/check-icon.swift`, run in CI, fails on a wrong size, an alpha channel, or a blank icon; it rejected the old PNG and accepts the new one. Observed: the new build shows the terracotta icon on the Home Screen and in Spotlight, while older simulator installs remain black. The name and a layered Icon Composer icon still need the owner's decision.
- **Reading theme scope (#33).** The chosen theme now styles only the reader, presented full screen, and its `Aa` sheet. The Library, Settings, Imports and sign-in follow the system light/dark setting. Observed: with Dark chosen and the system in Light, the reader and its bars were dark, while Settings and the Library stayed light. Updated tests assert both behaviours. Opening an article now uses a zoom transition from the row into a full-screen presentation, with the standard Close button; an edge swipe also dismisses it.
- **iOS 26 chrome (#33).** `+` and `⋯` sit in separate glass groups (`ToolbarSpacer`, compiled only with the iOS 26 SDK). Section headers use title case.
- **Reader (#32).** Agent briefs list up to five cited sources in the header. With Reduce Motion on, the bars no longer recede on their own; a tap toggles them without animation. New articles carry the source page's language (`<html lang>`), validated against a BCP 47 pattern, so hyphenation applies. Already-downloaded articles gain it only when re-prepared.
- **Accessibility (#31).** Article text honours Bold Text (weight 600), with a regression test that position is kept. On the iPhone 16e at xxxLarge with Increase Contrast on, the Library and reader showed no clipping or truncated titles, and the warning used its high-contrast colour. Swipe actions were not checked with VoiceOver running; a hosted attempt to read them from the accessibility tree found no custom actions, so that check is left for a device.
- **System integration (#36).**
  - Spotlight indexes downloaded articles by title, source and author. Observed in Spotlight search.
  - A Continue Reading widget (small, medium, Lock Screen rectangular) and Home Screen quick action follow the last opened unfinished article. Observed: both show the article, and both open it in the reader.
  - Deep links `offlinereader://item/<id>` open an article. Observed.
  - App Shortcuts: "Continue reading in Offline Reader" and "Save a link to Offline Reader". These compile and their metadata is generated; they were not run through Siri or the Shortcuts app.
  - Signing out clears the index, widget, quick action and last-opened record.
  - Opening a Spotlight result in the preview app was not verified, because Spotlight launched another local build holding the same synthetic titles.
- **Tests.** 25 backend, 37 Core and 18 native tests pass, and the unsigned device build passes. New tests cover deep links, Continue Reading selection, the App Group snapshot, Bold Text, the reading-theme scope, and the source-language tag.
- **Signing.** The widget is a new extension, `com.akhilvuputuri.offlinereader.widget`, in the same App Group. Automatic provisioning must register it before the next signed device build.

### Reader 0.3.2 released, 14 October 2026

- [Reader 0.3.2](https://github.com/akhilvuputuri/offline-reader/releases/tag/v0.3.2) (build 7) was released from `2263fc4b93d064a99d262bfca4c0f4a163bc6abe`, PR #41's merge commit from PR head `015bc45`. It covers the issues recorded in the section above.
- **Before merge.** CI passed backend, Core and native presentation tests, the icon check, and device, simulator and preview compilation. Reported: PR #41's review comment records an independent review with no high-severity findings, and all seven findings fixed. The comment names no reviewed SHA. The build-7 bump (`015bc45`) was committed alongside the fixes, and no re-review of that final head is recorded.
- **Not done at release** (per the release notes).
  - No physical-iPhone installation and no TestFlight.
  - The widget is a new extension, so the next signed build needs automatic provisioning to register it.
- **No backend deploy recorded.** There is no recorded Northflank deploy of `2263fc4`. Article language tagging takes effect only after one.
- This section was added on 15 October 2026 to close the record gap. It contains only facts from the GitHub Release and PR #41.

### Shared a-stack workflow adopted, 14 October 2026

- This repository now follows the a-stack engineering workflow (`workflow@a-stack`, ref `workflow--v0.1.1`). AGENTS.md carries the shared non-negotiable rules and this repository's bindings: checks, reviewer, merge and release authority, Northflank and iPhone release verification, and this file as the record.
- `ios-design` moves from `ios-design--v0.1.0` to the same ref. That ref carries `ios-design` 0.1.1, where the skill content is unchanged and only the a-stack layout moved.
- `.codex/config.toml` enables both plugins for Codex.
- Documentation and configuration only. No app, backend or deployment change. Plugin loading in a trusted Claude Code session and in Codex is not yet observed in this repository.

### PageStash name and icon (#34), 14 October 2026

- **Name.** The owner chose **PageStash**. In exact US App Store title searches, nothing used it. A web product called PageStash exists at pagestash.app (web clipping and archiving), and pagestash.com is registered. The owner accepted that for differentiation. No trademark search was done.
- **What was renamed.** The home-screen name, Share Extension, widget, in-app messages and the OAuth connect page now say PageStash. Bundle identifiers, the project and the `offlinereader://` links keep the original name, so signing, installs and integrations are unaffected.
- **Icon.** Two cream pages tucked into a sleeve, on terracotta, with light, dark and tinted variants in the asset catalog. All three pass `check-icon.swift` in CI.
  - The separate layers are in `design/icon-layers/` for an Icon Composer `.icon` once CI uses Xcode 26; Xcode 16.4 cannot compile `.icon` files.
  - The sign-in screen shows the mark as a rounded tile beside the name.
  - Observed: the PageStash icon and name on the simulator Home Screen.
  - The compiled assets contain the dark and tinted renditions. The simulator Home Screen kept the light icon in dark mode, because the Home Screen icon style is a separate setting the tooling could not switch; check it on the device.
- **Tests.** 25 backend, 37 Core and 18 native tests and the unsigned device build pass. The bundle shows PageStash 0.4.0 (build 8).

### PageStash 0.4.0 shipped, 15 October 2026

- PR #42 conflicted with #43 at first merge. An automation step then published a v0.4.0 release on `6d1d5c5` (without PageStash) and closed #34. Both were reverted within minutes: the release and tag were deleted and #34 was reopened.
- The branch merged `main` and dropped agent commit trailers per AGENTS.md. The independent re-review approved `f735854`. CI passed on it. It was merged with `--match-head-commit` as `ce18a89`, with an identical tree.
- [v0.4.0](https://github.com/akhilvuputuri/PageStash/releases/tag/v0.4.0) is tagged on `ce18a89`. #34 is closed.
- **Backend (tested).** Northflank build `deluxe-support-9320` deployed `ce18a89` to `reader-api`: Running, 1/1 passing probes, 0 restarts. Live `/health` returned 200, anonymous `/v1/library` 401, and OAuth discovery 200. This deploy also brings the 0.3.2 article language tags and the PageStash consent page.
- **iPhone (tested).** A signed Release build of `32bbd6a` (app code identical to `ce18a89`) was installed and launched on the owner's iPhone 17 as PageStash 0.4.0 (8), with the widget extension provisioned.
- **Deferred:** dark and tinted Home Screen icons on the device, and the sign-in header at accessibility sizes.

### Trash, app-wide theme and Settings button, 15 October 2026

Requested by the owner after using 0.4.0 on the iPhone.

- **App-wide theme.** The chosen theme (Light, Sepia, Dark or System; default System) again applies to the Library, Settings, sheets and the reader, replacing the reader-only scope from #41. Settings → Appearance says so. Tested: synthetic preview, Sepia applied to the Library and Settings. The updated `SettingsThemeTests` assert that Settings follows each theme.
- **Settings button.** A gear at the top left of the Library; Settings left the ⋯ menu. Tested: synthetic preview.
- **Trash.**
  - Delete in the Library, Archive and Imports now moves an item to Trash, a separate screen from Archive (⋯ → Trash, with a count). It shows "Moved to Trash · Undo" and supports shake to undo. No confirmation, because it is reversible.
  - In Trash, items can be restored (button, swipe or menu) or deleted permanently (confirmed), and Empty Trash is confirmed. Items are purged after 30 days by the server's hourly cleanup.
  - Saving a trashed link again restores it.
  - Trashed items leave Spotlight and Continue Reading, are not auto-downloaded, and keep their existing download until purged.
  - Backend: additive `items.trashed_at` column and a `trashed` patch field.
- **Tests.** Tested: moving to Trash with Undo, restoring from Trash, and the Undo bar clearing after a restore elsewhere. Tests: 26 backend (new: trash, restore, re-save restore, 30-day purge), 39 Core (new: trash survives refresh, server trash time decodes) and 18 native, plus the backend build and audit, unsigned device and simulator builds, and the icon checks.
- **Deferred.**
  - The 30-day purge on production (needs the backend deploy).
  - Trash on the physical iPhone.
- **Review of `36bc832`.** APPROVE, with four findings fixed in the next commit:
  - **Rejected edits (Medium).** A rejected edit no longer stops a device's sync. A 404 whose body is the backend's "Item not found.", for example an item purged from Trash, drops the edit. Other 4xx responses, including other 404s, keep the edit but still pull the library; they record an `edit_rejected` diagnostic and show a message when the sync run finishes. Every caller that shared that run shows the same result. The message reappears on later syncs while the edit is still rejected. Known limit: if a full-manifest rerun starts before an earlier caller reads the result, the message can wait until the next sync. A unit test covers the status mapping; the sync loop itself is untested.
  - **Collections** are capped at 20 per article in the app, matching the server, so that path can't be rejected.
  - **Replays.** A retried save with the same idempotency key no longer restores an item from Trash.
  - **Delete Permanently** re-checks that the item is still in Trash.
  - **New tests:** replay, a limited connection, the purge leaving items not in Trash untouched, and an edit for a purged item being rejected.
- **Re-review of `e22a274`.** APPROVE. Its non-blocking notes are handled in the next commit: the 404 body check, the collections cap, the diagnostic and message for rejected edits, and this wording.
- **Re-review of `84e7f07`.** REQUEST CHANGES: the rejected-edit message was cleared when the sync finished. Fixed in the next commit by showing it after the sync. The same commit uses specific diagnostic key names, compares the truncated collection name for the cap, and marks the message constant `nonisolated`.
- **Re-review of `ed7236b`.** REQUEST CHANGES: overlapping or joined syncs could still erase the message. Fixed in the next commit: the text is reset when a run starts (inside the coordinator's operation) and is no longer cleared after reading.
- **Release order (required).** Deploy and verify the backend before installing this app build. Otherwise an older server rejects `trashed` edits, which are then kept until the server supports them.
- **Records from #42.** The re-review approved `f735854`. Its non-blocking notes are handled here: the `AGENTS.md` title and icon check, and the icon file destinations in `design/icon-layers/README.md`. The stacked sign-in header at accessibility sizes remains untested, because the iPhone 16e simulator hung.

### PageStash 0.4.1 shipped, 15 October 2026

- PR #45 went through five review rounds, all findings fixed. Approved heads: `36bc832`, `e22a274` and `2892867`. Changes were requested on `84e7f07` (the rejected-edit message was cleared) and `ed7236b` (a shared sync run could erase it).
- `main` gained #44 before the merge. The merge guard stopped instead of releasing. The branch merged `main` as `e934792`, which was reviewed and approved, and passed CI. It was merged with `--match-head-commit` as `d7432f1`, with an identical tree.
- **Backend first, as required (tested).** Northflank build `airy-vessel-2674` deployed `d7432f1` to `reader-api`: Running, 1/1 passing probes, 0 restarts. The additive `items.trashed_at` migration ran before the server listened. Live `/health` returned 200, anonymous `/v1/library` 401, and OAuth discovery 200.
- [v0.4.1](https://github.com/akhilvuputuri/PageStash/releases/tag/v0.4.1) (build 9) is tagged on `d7432f1`.
- **iPhone (tested).** A signed Release build of `d7432f1` (app, Share Extension and widget all 0.4.1 (9)) was installed and launched on the owner's iPhone 17.
- **Deferred:**
  - Trash on the device.
  - The 30-day purge in production (first eligible items 30 days after first use).
  - The rejected-edit sync loop has no automated test; only its status mapping is unit-tested.

### Saved-article metadata for assistants (opt-in), 15 October 2026

- **Change.** The owner asked for Chief's news bulletin to learn from what they save, including Safari saves. A new per-connection `interests` grant, off by default and switchable only from the app, lets an agent call `list_saved_articles` (MCP) or `GET /v1/interests/saved`. These return title, link, site and save time of non-deleted articles, newest first, keyset-paged with a microsecond-exact cursor. Briefs, content, collections and reading state are never returned. Settings → Assistant connections shows a **Share saved-article titles** switch per connection. Revoking a connection deletes its grant. OAuth scopes are unchanged; the app switch is the authorization.
- **Tested.** 26 backend tests pass, including the new test (extended after review with forged cursors, out-of-range times and DateStyle/time-zone independence): refused before opt-in; an agent cannot grant itself (403); unknown connection 404; complete newest-first paging across sub-millisecond timestamps; brief excluded; HTTP fallback; other connections still refused; the grant is removed on revocation. Discovery now lists four tools. The unsigned simulator build passes.
- **Independent review (Opus 5.5) of `fc5bbc4`: APPROVE**, with eight P3 findings and its own executable checks: idempotent upgrade with row-level security, cross-owner/refresh/app-connection refusals, cascade on account deletion, tie-heavy paging, input parsing and index use. Addressed in the follow-up commit:
  - Forged cursors and out-of-range `since` values return 400, not 500.
  - The cursor is a fixed UTC microsecond form, independent of DateStyle and time zone (tested).
  - OAuth revocation and the expiry sweep delete the connection's grant.
  - An unparseable stored link is skipped instead of failing the page.
  - Each article reports `prepared`.
  - The switch updates at once, sends one request at a time, restores itself on failure and has a per-connection VoiceOver label.
  - The footnote mentions save times and shows only when there are connections.
  - The README, integrations checklist and OAuth consent copy are updated.
  - Not changed: links are returned with their query strings (disclosed in the copy and adapter doc), and the calling agent's own saves are included (intended: they are owner-requested saves).
- **Merged with main (Trash, #45).** The listing now also excludes items in Trash; a test trashes and restores one. Round 2 re-review approved `df3af43`, and the merge re-review approved `2406ed0`. A later merge brought in only #47's release record (docs).
- **Not yet done.** Re-review of the merge, merge, Northflank deploy, an app build carrying the switch, and owner acceptance with Chief's connection. The `ios-design` verification matrix (Dynamic Type, dark/Sepia, VoiceOver) has not been run for the new switch.

### Repositories renamed; workflow re-pinned, 15 October 2026

- The GitHub repository `akhilvuputuri/offline-reader` is now `akhilvuputuri/PageStash`. The shared skills repository `akhilvuputuri/a-stack` is now `akhilvuputuri/skills`, and its marketplace is now named `skills`. Reported: both renamed with `gh repo rename`, and the old URLs still resolve through GitHub's redirect. Links in dated entries above keep the old names.
- The marketplace pin moves to `skills` at `workflow--v0.1.2`, which carries `workflow` 0.1.2 and `ios-design` 0.1.2. The plugin IDs are now `workflow@skills` and `ios-design@skills`. AGENTS.md, `.claude/settings.json` and `.codex/config.toml` change together. The skill content changes only in naming, plus migration steps in the adopt skill.
- Tested, scratch homes: installing from GitHub at `workflow--v0.1.2` works in Claude Code (`workflow@skills` and `ios-design@skills` at 0.1.2), Codex 0.159.2 (both plugins at 0.1.2) and `npx skills` 1.5.18 (8 skills). The settings JSON and Codex TOML parse. Not observed: Claude Code or Codex loading the pin in a trusted session of this repository.
- **Review of `b852049` (Opus 5.5): REQUEST CHANGES.** (1) Medium: removing only the Codex `a-stack` marketplace left `workflow@a-stack` and `ios-design@a-stack` enabled, so every shared skill loaded twice (reviewer tested in a scratch `CODEX_HOME`). AGENTS.md now removes both plugins first. (2) Low: README still said the repository kept its old name. Fixed.
- Documentation and configuration only. No app, backend or deployment change. The Northflank GitHub connection was not rechecked after the rename. Confirm it on the next backend build.

### Workflow re-pinned to workflow--v0.1.3, 15 October 2026

- The pin moves from `workflow--v0.1.2` to `workflow--v0.1.3` (akhilvuputuri/skills `f5aef0a`), which carries `workflow` 0.1.3 and `ios-design` 0.1.3. One ref covers both current versions.
  - Workflow 0.1.3 completes the Codex steps for moving off `a-stack` in the adopt skill (akhilvuputuri/skills#10).
  - ios-design 0.1.3 adds field notes from shipping PageStash (akhilvuputuri/skills#9).
- Tested, scratch homes: installing from GitHub at `workflow--v0.1.3` gives `workflow@skills` and `ios-design@skills` at 0.1.3 in Claude Code and in Codex 0.159.2.
- Documentation and configuration only. Not observed: a trusted session of this repository loading the new pin.

### Re-pinned to the single skills plugin, 15 October 2026

- akhilvuputuri/skills now ships one plugin, `skills@skills`, released as `skills--v0.2.0` on `d3af64e` (akhilvuputuri/skills#11). It replaces `workflow@skills` and `ios-design@skills`. The skill content is unchanged apart from migration notes in the adopt skill. `CORE.md` moved to the repository root, and `ios-design` to `skills/ios-design`.
- The pin moves to `skills--v0.2.0`. `.claude/settings.json` and `.codex/config.toml` enable `skills@skills` only. AGENTS.md updates its CORE.md link, the plugin name, the Codex and npx commands, the ios-design path, and the steps for removing the old plugins.
- Tested, scratch homes, installing from GitHub at `skills--v0.2.0`:
  - Claude Code: `skills@skills` 0.2.0 with 8 skills and 1 SessionStart hook.
  - Codex 0.159.2: each of the 8 skills loaded once.
  - `npx skills` 1.5.18: 8 skills.
- **Upgrade from the `workflow--v0.1.3` pin, tested from GitHub sources in scratch homes:**
  - **Codex:** the AGENTS.md steps leave only `skills@skills` 0.2.0.
  - **Claude Code** (project scope, as installed through this repository's settings):
    - After the new settings are pulled, the old plugins show as disabled.
    - `claude plugin uninstall … --scope project` removes them. Without `--scope` it fails.
    - `marketplace update` does not move the registered marketplace to the new ref. Re-adding it at `skills--v0.2.0` with `--scope project` does, and installing `skills@skills` then succeeds.
    - Because `.claude/settings.json` is committed in Claude Code's own key order (`enabledPlugins` first), those commands leave the file unchanged.
- **Hypothesis, not observed:** a restarted Claude Code session in a trusted checkout moves to the new ref on its own. The binary contains reconciliation for a changed marketplace `ref`, but that would need a model session.
- **Independent review** (Opus 5.5) of `12f3e26`: **REQUEST CHANGES**.
  - The Claude uninstall steps lacked `--scope project`.
  - The "Updating the pin" Codex advice failed for a marketplace already registered at another ref.
  - This entry overstated a local-clone migration test.
  - All three are fixed above and in AGENTS.md.
- Documentation and configuration only. Not observed: a trusted session of this repository loading the new pin.

### PageStash 0.4.2 release, 15 October 2026

- **Change.** The owner asked for the app on their iPhone to be updated. This release ships #46, the per-connection **Share saved-article titles** switch, which was merged but never built for a device. It also bumps the version to 0.4.2 (build 10) in `scripts/generate-project.py`, with `project.pbxproj` regenerated, and fixes the review findings below. Apart from #46 and these fixes, the app hasn't changed since 0.4.1.
- **Backend first.** The app's switch sends `PATCH /v1/connections/:id` with `interests`, and the backend before #46 has no PATCH route for it and returns 404, so the merged SHA is deployed to Northflank before the app is installed.
- **Checks (tested, on the release branch):**
  - Backend: `npm ci`, `npm run check`, 27/27 tests, `npm run build`, and `npm audit` with 0 vulnerabilities.
  - ReaderCore: `swift test`, 40 tests pass.
  - The unsigned device and simulator `xcodebuild` builds succeed.
  - The ReaderCore run used a fresh `--scratch-path`, because the checkout's `.build` cache records a module-cache path from the repository's earlier location and fails before compiling. The cache was left in place.
- **Independent review of `8c58feb` (Opus 5.5): APPROVE**, with findings in #46's code. Fixed before shipping:
  - **Medium, Revoke had no confirmation, and the switch's row could trigger it** (the reviewer's hypothesis, from SwiftUI's Form behavior and the borderless buttons elsewhere in the app; not reproduced before the fix). It was a default-style button in the same Form row as the switch. Revoke is now borderless, so only the button acts, and it asks "Revoke “name”?" before revoking. Its destructive red is restored, because borderless took the theme's ink. Its VoiceOver label names the connection.
  - **Low, stale reload.** A slower, older connections response could overwrite a newer one and show a stale switch. Each response now applies only if it is the latest request.
  - Not changed: a successful switch change still clears an earlier unrelated error.
- **Also fixed (ios-design):** the sharing footnote used `.secondary`, which reads too faint on Sepia. It now uses the theme's `secondaryInk`, like the app's other footnotes.
- **Debug-only preview connections.** Under `--preview-library`, Assistant Connections now shows two synthetic connections (Chief on, Telegram off), and switching or revoking changes only local state. This is compiled only in Debug builds.
- **Simulator checks, preview bundle on an iPhone 17 Pro with iOS 26.3, Sepia (tested):**
  - Tapping the label "Share saved-article titles" did nothing: no revoke and no change to the switch.
  - Revoke showed the confirmation, and dismissing it kept the connection.
  - Revoke is red, and the footnote matches the other footnotes.
  - At accessibility-extra-extra-extra-large, the switch label wraps, and the name and Revoke stay on one line.
- **Rerun after the fix:** native tests 18/18 and the unsigned device build pass.
- **Deferred:**
  - Dark theme and VoiceOver on the switch were not checked visually. The colors come from contrast-tested tokens and system red.
  - Owner acceptance of the switch with Chief's connection.
- **Re-review of `d5bb693` (Opus 5.5): APPROVE.** The reviewer repeated the simulator checks:
  - Tapping the name, the switch label or the empty row did nothing.
  - Revoke showed the confirmation; confirming on Telegram removed only that row.
  - The Release binary contains none of the preview fixture strings.
  - Low findings and a nit, not fixed:
    - The confirmation popover points at the middle of the list, not at the Revoke that was tapped.
    - If the newest list request fails, an older successful response is still ignored, so the rows can stay stale until the next load. The switch positions stay correct.
    - A failed older request can still show its error.
    - Nit: Revoke is a text button and may be smaller than 44 pt.
- **Merged** with `--match-head-commit d5bb693` as `9b001e3`, with an identical tree, after CI passed the backend and iOS jobs.

### PageStash 0.4.2 shipped, 15 October 2026

- **Backend first (tested).** Northflank build `peaceful-mass-6217` of `9b001e3` was started manually from the service's Commits page and deployed to `reader-api`.
  - **How Northflank deploys (reported, unchanged by this release).** The service shows CI (build on push) off and CD on: "Always deploying latest builds from the branch main". The same CD setting was shown during the 0.4.0 and 0.4.1 deploys.
  - So a merge builds and deploys nothing, which is why #46's backend wasn't live until now. Only a manually started build of `main` deploys, and it deploys once it finishes. That is the manual-build process AGENTS.md and DEPLOYMENT.md describe, and this docs-only PR won't deploy anything.
  - DEPLOYMENT.md's "Use manual deployments" is accurate for builds, but doesn't mention that a finished build deploys without a separate step. A follow-up could say so.
  - Running, 1/1 passing probes, 0 restarts, and 0% 5xx.
  - Live `/health` returned 200, anonymous `/v1/library` 401, and OAuth discovery 200.
  - The new routes answer: anonymous `PATCH /v1/connections/:id` changed from 404 to 401 once the new instance was serving, and `/v1/interests/saved` returned 401.
  - Northflank's GitHub source shows `akhilvuputuri/PageStash`, which confirms the connection after the repository rename.
- [v0.4.2](https://github.com/akhilvuputuri/PageStash/releases/tag/v0.4.2) (build 10) is tagged on `9b001e3`.
- **iPhone (tested).** A signed generic Release build of `9b001e3` (Apple Development, team U44PG44XMJ) was installed and launched on the owner's iPhone 17. The app and both extensions are 0.4.2 (10), and `devicectl` lists PageStash 0.4.2 (10).
- **Deferred:**
  - Owner acceptance of the switch with Chief's connection.
  - Dark theme and VoiceOver on the new row.

### Reading position could stop saving; flaky web-view restoration test, 15 October 2026

- **Failure.** `ArticleWebViewTests.testLongHeaderScrollAndFontThemeRestoration` failed once in CI: run 38751647140, the pull-request run on the docs-only `4e1279e`. Its push run on the same commit passed. It was the only failure among the last 40 runs of the workflow. The error was "Reader did not settle before deadline": a `waitFor` condition wasn't met within its 10 s budget.
- **Which wait (measured).** The thrown error's backtrace in the run's result bundle names the first-load wait (origin/main line 91: not loading, not restoring, header height above 0). No mid-test snapshot was attached, which agrees. Other tests in that run took as long as in a passing run, so a uniformly slow runner is a weak explanation. The test's 40.6 s includes the 10 s timeout itself. Passing CI runs take this test 10–16 s, against about 1.5 s locally.
- **App bug (reproduced).**
  - `present` measured the styled document once. Restoring finished only when WebKit's native content size matched that measurement within 2 points.
  - If the document lays out again after the measurement, the native size never matches, so `restoring` stays set. While it is set, `save` doesn't record the reading position and the bars don't recede, until the next presentation change.
  - **Reproduced** in a new test step: add content just before and just after the measurement in one queue of scripts. On the previous code, with only a stub property added so the test compiled, the step timed out after 30 s with `restoring=true` and the content size settled at 38,784 pt.
  - The reproduction injects document content from the test. The app disables page JavaScript, so in the app only a natural late layout pass (for example a late viewport or zoom update in a cold web process) could cause this, and none has been observed.
  - **Hypothesis (not observed in CI):** the CI failure on a cold first load was this same state, from such a late layout pass.
- **Fix (app).** When the native size doesn't match, the reader measures the document again with a read-only script, one request at a time. If the document changed, it uses the new heights. If not, the native size is still catching up, and the existing content-size observer retries. A size change that arrives while a measurement is in flight triggers one more check after the reply. A new presentation resets the state.
- **Test.**
  - The new step above.
  - Each wait has a 30 s deadline measured by the clock, and checks one final time after the deadline.
  - A timeout fails at the waiting line and reports the reader's state: restoring, font size, appearance, header height, measured and native content height, zoom scale, bounds and loading.
  - The test holds the coordinator and web view weakly.
- **Checks (tested, iOS 26.3 simulator):**
  - The restoration test passed 20 of 20 iterations.
  - Native tests pass 18/18.
  - The unsigned device build succeeds, with no new warnings in the app or test targets.
- **Independent review of `233ee87`** (the test-only first version): **REQUEST CHANGES.** It corrected the diagnosis: the failing wait was the first load, and the runner wasn't uniformly slow. It flagged the stuck-`restoring` risk and asked for these diagnostics. All of that is addressed above.
- **Not verified / follow-ups:**
  - Behavior on the iOS 18.5 runtime locally.
  - Whether the CI flake is gone, which needs more runs.
  - The reader still doesn't handle a WebContent process crash (`webViewWebContentProcessDidTerminate`).
  - The `ios` CI job has no `timeout-minutes`.

### PageStash 0.4.3 release, 15 October 2026

- **Change.** Ships #53 to the owner's iPhone. The reader no longer stops saving the reading position when an article lays out again after being measured. It also bumps the version to 0.4.3 (build 11) in `scripts/generate-project.py`, with `project.pbxproj` regenerated. Apart from #53, nothing has changed in the app or backend since 0.4.2 (`9b001e3`). So there is no backend deploy: Northflank keeps `peaceful-mass-6217`.
- **Checks (tested, on the release branch):**
  - ReaderCore: 40 tests pass.
  - The unsigned device and simulator builds succeed.
  - Native tests pass 18/18.
  - CI on #53's final head `b545abc` passed both iOS jobs, which run the iOS 18.5 simulator.
- **Independent review of `8d7843d` (Opus 5.5): APPROVE.** The pbxproj matches the generator, and the app and both extensions build at 0.4.3 (11). It confirmed that only #53 touched `ios/` or `backend/` since `9b001e3`. Native tests passed 18/18 on its iOS 26.3.1 simulator. After CI on the PR passed, it was merged with `--match-head-commit 8d7843d` as `ca52825`, with an identical tree.
- [v0.4.3](https://github.com/akhilvuputuri/PageStash/releases/tag/v0.4.3) (build 11) is tagged on `ca52825`.
- **iPhone (tested).** A signed generic Release build of `ca52825` (Apple Development, team U44PG44XMJ; the app and both extensions at 0.4.3 (11)) was installed and launched on the owner's iPhone 17. `devicectl` lists PageStash 0.4.3 (11).
- **Deferred:** observing the fix on the device. The stuck state has only been reproduced with injected content.

### Backend crash loop from one import, 19 October 2026

- **Reported.** The owner saw an article stuck on downloading.
- **Device (tested, read-only copy of the app's database, kept outside the repository).** The item was a link to `www.watsons.com.sg`, saved 16 October 06:39 UTC. On the device it had `status=processing`, content version 0 and no assets, so there was nothing to download. The server never finished preparing it.
- **Production (reported, from the Northflank service page and logs).**
  - `reader-api` at `9b001e3` showed "Up 2 hours, 13 restarts" and "1 issue reported by pods". At least 16 earlier pods had been terminated, most after 25 restarts, across about three days.
  - Every exit had the same stack: `node:events` "Unhandled 'error' event", `RequestAbortedError` (`UND_ERR_ABORTED`) emitted by undici's `BodyReadable._destroy`, from `safeFetch` (`dist/fetch.js:78`, the non-200 branch's `response.body.destroy()`), from `prepareArticle`, `runOne` and `ImportWorker.tick`. Exits came about 10 minutes apart, matching the job lease.
  - Other saves were still prepared between crashes. The API was briefly unavailable on each restart.
- **Mechanism (tested locally, Node 22.15.0, undici 7.30.0; the independent reviewer confirmed it over HTTP and HTTPS).**
  - When an unread response body has fully arrived (a short error page, or a redirect with a small or empty body), `destroy()` makes undici emit `RequestAbortedError` on the next turn with no listener, and Node ends the process. A body still streaming is protected by undici's own no-op listener and doesn't crash.
  - The process ended before `runOne` could record the failure. The job's lease then expired, and the next claim crashed again. Attempts are counted at claim, but the three-attempt limit was only applied in the catch block, so the job never ended.
  - **Hypotheses:** Watsons answered with a short block or challenge page. Before this fix, any source that redirected with a fully received body would also have crashed the process.
- **Fix.**
  - `fetch.ts`: `discard(body)` attaches an error listener before destroying a body. All five early exits in `safeFetch` use it.
  - `service.ts`: a claimed job that already has more than `MAX_ATTEMPTS` (3) attempts ends as a bookmark with "Import could not complete. Retry from Imports." without being fetched again. Retry from Imports creates a fresh job, with attempts back at 0.
- **Tests (tested, both checked by mutation).**
  - The `discard` test fetches a fully received 403 page and an empty-body 302 from a local server, then discards each unread body. Replacing `discard` with a bare `destroy()` fails it with an uncaught `UND_ERR_ABORTED`.
  - The attempt-guard test covers two cases. After three crashed claims (attempts 3, expired lease), the next claim makes the item a bookmark even though preparing would now succeed; it isn't claimed again, and Retry then prepares it. After two crashed claims, the next claim still prepares the article. Changing the guard to `>=` fails it.
  - Backend: 29/29 tests, `npm run check`, `npm run build`, and `npm audit` with 0 vulnerabilities.
- **Independent review of `fada680` (Opus 5.5): REQUEST CHANGES.** It confirmed the fix and the guard, reproduced the crash locally, and showed that the first version's test used a still-streaming body that couldn't fail. It also corrected an earlier claim in this entry that the crash didn't reproduce locally. All of this is addressed above.
- **Not verified until deploy:**
  - The restarts stop.
  - The Watsons item becomes a retryable import on the owner's phone.

### Save links from articles, 19 October 2026

- **Change.** The owner asked for links in downloaded articles to be saved for later by holding them.
  - Holding an `http`/`https` link in the reader shows the system link menu with **Save to PageStash** first, titled with the link's host, followed by the system's own actions (Open, Add to Reading List, Copy Link, Share). It has no web preview, so holding a link never loads the page.
  - Other links and images get WebKit's default menu unchanged (the delegate passes `nil`).
- **Offline-safe.** A save uses the share extension's queue (`SharedSaveStore` with `ShareServices.deliver`). The link is validated and stored on the device first, with its own operation key, then sent. If delivery fails it stays queued, and the existing sync sends it later. While it is being prepared it is listed in Imports, the same as a shared link.
- **Feedback.**
  - "Saving…" shows at once. Holding the same link again while it is sent does nothing.
  - The result is chosen by `LinkSaveResult.describing`, from the record's state and the server's status:

    | Server result | Message |
    | --- | --- |
    | Queued or processing | "Saved. PageStash is preparing it." |
    | An existing ready item | "Already in PageStash." |
    | An existing failed item | "Saved, but it couldn't be prepared. Retry from Imports." |
    | Network failure | "Kept on this iPhone. PageStash sends it later." |
    | Server reason, such as the queue limit | that reason, plus "Kept on this iPhone to send later." |
    | Sign-in required, or rejected | a problem message |

  - Successes fade after 4 s; problems use the warning color and stay until tapped. A haptic and a VoiceOver announcement accompany each result.
  - The fade is a deliberate exception to `ios-design`'s "nothing important disappears on a timer": the save stays listed in Imports.
  - The debug-only preview store now includes an `example.com` link and an email link. In preview mode a save reports success without any network call.
- **Tests (tested).** A ReaderCore unit test covers every message: ReaderCore 41 tests, native tests 18/18, and the unsigned device build has no new warnings in the changed files.
- **Simulator checks (tested, preview bundle, iPhone 17 Pro, iOS 26.3, Sepia):**
  - Holding the web link showed "example.com", Save to PageStash, then the system actions. Saving showed "Saved. PageStash is preparing it." above the toolbar.
  - Holding the email link showed WebKit's default Email, Message, Add to Contacts and Copy Email menu.
  - Holding and dismissing the menu kept the bars visible.
- **Independent review of `9cc758d` (Opus 5.5): REQUEST CHANGES.** All addressed above.
  - The success copy was wrong for an existing ready or failed item, and the app never sees `already_saved`.
  - "Sent when you're online" was shown even when the server refused for now.
  - Non-saveable links had lost WebKit's default menu.
  - Repeated taps re-sent a save that was still in flight.
  - The fade was undocumented.
- **Not verified:**
  - A real save against the backend from the reader (preview mode makes no network calls). The delivery path is the existing share-extension path, which `ShareSaveTests` cover.
  - Saving while offline on a device.
  - Holding a link with VoiceOver, and Dark theme and the largest text sizes for the message.

### PageStash 0.4.4 release, 19 October 2026

- **Change.** Ships #56, saving links from articles by holding them, to the owner's iPhone. It also bumps the version to 0.4.4 (build 12) in `scripts/generate-project.py`, with `project.pbxproj` regenerated, and adds a blank line before the link-saving entry above.
  - The backend is unchanged since #57's deploy (`b430bdb`, Northflank `adorable-train-8027`, recorded below). The feature uses the existing save endpoint, so there is no backend deploy.
- **Checks (tested, on the release branch):** ReaderCore 41 tests pass, the unsigned device and simulator builds succeed, and native tests pass 18/18.

- **Independent review of `c501a14` (Opus 5.5): APPROVE.** It confirmed:
  - the pbxproj matches the generator, and every target is at 0.4.4 (12);
  - only #56 changed `ios/` since `ca52825`;
  - `backend/` equals `b430bdb`;
  - native tests pass 18/18 and ReaderCore 41 tests pass on its export.
- **Merged.** After CI on the PR passed, it was merged with `--match-head-commit c501a14` as `5059f55`, with an identical tree.
- [v0.4.4](https://github.com/akhilvuputuri/PageStash/releases/tag/v0.4.4) (build 12) is tagged on `5059f55`.
- **iPhone (tested).** A signed generic Release build of `5059f55` was installed on the owner's iPhone 17 (Apple Development, team U44PG44XMJ; the app and both extensions at 0.4.4 (12); the preview link is not in the Release binary). `devicectl` lists PageStash 0.4.4 (12).
- **Not confirmed:** launching from the Mac. It failed with `FBSOpenApplicationServiceErrorDomain` error 1, likely a locked phone, and then the device disconnected.

### Crash-loop fix deployed, 19 October 2026

- **Deploy (reported, from Northflank).** #57 merged as `b430bdb`. Northflank build `adorable-train-8027` of `b430bdb` was started manually from the Commits page and deployed to `reader-api` by the service's existing deploy-on-build setting.
- **Live checks (tested):**
  - `/health` returned 200, anonymous `/v1/library` 401, and OAuth discovery 200.
  - Anonymous `PATCH /v1/connections/:id` returned 401.
  - A health check every 15 s for 15 minutes after the deploy returned 200 all 60 times.
- **Restarts stopped (reported, from Northflank).** "Up 19 minutes, 0 restarts". The previous build had crashed about every 10 minutes, at each lease expiry.
- **Not verified:** the Watsons item becoming a retryable import on the owner's phone. The guard should end its job on the first claim after the old lease expired.

### Internal TestFlight as the release channel, 19 October 2026

- **Decision (reported).** The owner asked to switch app releases to TestFlight so updates arrive without connecting the iPhone to the Mac. The installed build's profile, valid until 8 October 2027, uses an App Group, which confirms the paid Apple Developer Program. A free team would get 7-day profiles.
- **Change.**
  - `scripts/upload-testflight.sh` refuses to run unless the tree is clean, HEAD is `origin/main` after a fetch, and the project matches the generator. It then archives a Release build, and uploads it with `ios/ExportOptions-TestFlight.plist` (`app-store-connect`, destination `upload`, team `U44PG44XMJ`, automatic signing, `testFlightInternalTestingOnly`). It authenticates through the Apple account signed in to Xcode and stores no credentials. Output goes to the ignored `work/` directory.
  - `docs/DEPLOYMENT.md` steps 5–6 describe the owner-only one-time setup and the per-release upload.
  - `AGENTS.md` makes internal TestFlight the authorized app release channel. App Review, external testers and App Store publishing still need a specific request.
- **Checks (tested).** `plutil -lint` passes on the export options, and `sh -n` passes on the script.
- **Not yet done:**
  - The owner's App Store Connect setup (app record, agreements, encryption and privacy answers, internal tester).
  - The first upload, its processing, and installation through TestFlight.
  - The owner's export compliance answer for each build (or the `ITSAppUsesNonExemptEncryption` key). Without it, every build waits at Missing Compliance.
- **Independent review of `600ed8b` (Opus 5.5): REQUEST CHANGES.** All addressed above:
  - The per-build export compliance step was missing.
  - The script would upload any checked-out commit.
  - The signing rule conflicted with the distribution certificate Xcode creates.
  - The dirty-tree guard was fragile.

### First TestFlight build; export compliance key, 20 October 2026

- **#60 merged before its iOS CI finished.** It merged as `b5aa62e` at approved head `73ab5ca` while both iOS jobs were still pending, because the scripted wait timed out and its guard (`grep -v fail`) didn't require every check to pass. AGENTS.md allows only passing merges. Both iOS jobs then passed. #60 changed docs and the upload script only.
- **Setup (reported in the owner's browser).** The owner signed in to App Store Connect and asked for the app to be added. The agent created the app record (name PageStash, English (U.S.), bundle ID `com.akhilvuputuri.offlinereader`, SKU `pagestash`, Full Access; App Store Connect ID 6824560307). It also created the internal group "Owner" with automatic distribution, holding only the owner. The owner accepted the updated Apple Developer Program License Agreement themselves.
- **First upload (tested).**
  - `scripts/upload-testflight.sh` on `b5aa62e` (origin/main, 0.4.4 (12)) archived successfully. The export then failed: Xcode found no account with App Store Connect access for the team.
  - After the owner opened Xcode's Apple Accounts settings, which were signed in, rerunning the export from the same archive uploaded, at 20 October 00:04.
  - App Store Connect processed the build, which then showed Missing Compliance. The owner answered the compliance question for build 12 ("None of the algorithms mentioned above"), and the build became **Testing** for the Owner group, with 1 invite.
  - Not yet observed: installation from TestFlight on the iPhone.
- **Export compliance key (this change).**
  - At the owner's request, `ios/OfflineReader/Info.plist` and `Info-Debug.plist` declare `ITSAppUsesNonExemptEncryption = NO`, which is the owner's answer.
  - Checked in the code: the app uses only iOS-provided cryptography (URLSession HTTPS, Keychain `SecItem` calls and CryptoKit SHA-256), with no other packages.
  - `AGENTS.md` and `DEPLOYMENT.md` now say any new cryptography goes back to the owner. The key takes effect from the next uploaded build.
- **Upload script.** Archiving rewrote `xcshareddata/xcschemes/OfflineReader.xcscheme` in Xcode's format, leaving the tree dirty, so the next upload would refuse. After its guards pass, the script now restores the committed project on exit, including when the archive or upload fails.
- **Independent review of `1e787a5` (Opus 5.5): APPROVE.** It confirmed the key builds into the app as false, and that the app's only cryptography is CryptoKit SHA-256 hashing, Keychain calls and URLSession/WebKit HTTPS. Its Low findings are addressed: restore on every exit, the outdated "Not yet tested" line, and step 5's wording.

### Dependency audit fix, 28 October 2026

- **Problem (tested).** CI's `npm audit --omit=dev --audit-level=high` failed on `main` (`0eaae25`) and every PR, after advisories published since main's last green run on 19 October: dompurify (critical), undici, body-parser, zod (high), fastify, fast-uri, ip-address and qs (moderate).
- **Change.** `npm audit fix` updated the other packages within their existing ranges (all patch or minor). `package.json` raises zod from `^3.25.76` to `^4.6.7`, the only fix for its advisory and a major version that `npm audit fix` can't make, and `@modelcontextprotocol/sdk` from `^1.20.0` to `^1.32.2`, which accepts zod `^3.25 || ^4.0`. No source changes were needed.
- **Checks (tested).**
  - `npm audit --omit=dev --audit-level=high`: 0 vulnerabilities.
  - `npm run check`, `npm test` (29 passed, including OAuth, MCP discovery and execution, and the request-validation cases) and `npm run build` all pass.
  - A direct check that zod 4 still accepts the inputs the server relies on: Claude, ChatGPT and loopback OAuth redirect URIs, a custom-scheme redirect, random and development UUIDs, owner emails, and offset timestamps with microseconds. Strings that aren't URLs (`not a url`, `https://`, `//x.com`) are still rejected. As before, zod accepts other schemes such as `javascript:`; `normalizedURL` and the OAuth HTTPS rules remain what restricts them.
- **Behaviour changes from zod 4 (reviewed, accepted).**
  - `since` no longer accepts compact offsets such as `+0000`; `Z` and `+00:00` still work, as does every value the server emits.
  - `.uuid()` now requires RFC version and variant bits. Every ID the app creates comes from `randomUUID`, the development constant or Supabase (version 4), so none should be affected. Production IDs weren't checked directly.
  - MCP tool input schemas no longer advertise `additionalProperties: false`. Unknown arguments are still stripped.
  - `.url()` trims surrounding whitespace.
- **Independent review of `13f71be` (Opus 5.5): APPROVE.** Its notes are recorded above: the wording of the change, the URL claim and the behaviour changes.
- **Not yet done.** A backend deploy, which needs the owner's authorization.
### Reading context (owner-only AI), 28 October 2026

- **Request (reported).** The owner asked for a tap-to-show AI summary of an article in relation to what they have already read, gated to them because it calls a paid model, with room for a premium tier later. Owner decisions: OpenRouter; "read" means marked Done (progress 1 and archived); a 30-per-day cap on new generations; generated notes kept on the phone for offline use.
- **Change.**
  - Backend: `GET /v1/features`, plus `GET` and `POST /v1/items/:id/context`. Additive schema version 3 adds `account_entitlements`, `reading_contexts`, `item_excerpts` and `context_usage`, all with RLS on. Gating: the owner email, or an entitlement row. The feature is off without `OPENROUTER_API_KEY`. See [architecture](ARCHITECTURE.md#reading-context).
  - App: a **Reading Context** item in the reader's options menu, shown only when the server offers it, opening a themed sheet. Opening shows a saved note (device first, then server) and never generates; **Generate Summary** and **Regenerate** are explicit. Notes are stored in the local SQLite store per content version and removed with the item or at logout.
  - No new cryptography: the provider call is an ordinary HTTPS request from the server.
- **Checks (tested).**
  - Backend: `npm run check`, `npm test` (38 passed, 9 of them new) and `npm run build`. The new tests cover gating (owner, other account, agent credential, entitlement row, no key), Done-only history that excludes unread, scrolled-to-end, trashed and other accounts' items, dropped invented references, caching, regenerate, stale history, shared concurrent requests, the daily cap with a refund only when no completion came back, notes no longer citing deleted items, deletion cleanup, clipped titles and parser tolerance.
  - After merging the [dependency audit fix](#dependency-audit-fix-28-october-2026) from main: `npm audit --omit=dev --audit-level=high` reports 0 vulnerabilities, and `npm run check`, `npm test` (38 passed) and `npm run build` pass on zod 4. This change adds no dependency.
  - iOS: `swift test` in `ios/ReaderCore` (45 passed, 4 new: wire decoding, offline reopen for the same content version only, removal on delete, remembered feature flag), the unsigned device build, and the preview-identifier simulator build. All were re-run on the final review fixes.
  - Visual (tested on `b730300`; the opened sheet re-checked after the final fixes): the `--preview-library` synthetic store under `com.akhilvuputuri.offlinereader.preview` on the iPhone 17 Pro / iOS 26.3 simulator. The menu item, the Sepia-themed sheet at medium and large detents, every section, the inline error state, and wrapping at the largest accessibility text size were checked. A first install that session used the main simulator bundle identifier before switching to the preview identifier. Preview mode used only a temporary synthetic store, with no Keychain or network access.
- **Independent review of `b730300` (Opus 5.5): REQUEST CHANGES.** All addressed:
  - Blocking: a note saved on the phone never showed as stale, because the device copy was preferred and never refreshed. The sheet now shows it, then refreshes it from the server.
  - Blocking: the in-app disclosure left out the sites and opening lines that are sent.
  - A billed but unparseable answer was refunded, so a misbehaving model could spend past the cap. Now only a call with no completion is refunded.
  - Scrolling to the end synced progress 1, so unfinished articles counted as finished. History now also requires archived.
  - Saved notes kept citing deleted articles. Also fixed: an excerpt write racing deletion, a dedupe gap, unclipped titles, and the timeout message.
  - Accepted and documented: staleness with more than 200 finished items.
- **Delta review of `4c64532` (Opus 5.5): APPROVE.** Two follow-ups were applied: a slow refresh can no longer replace a note generated in the open sheet or a newer device copy, and this record now says which commit each check covered.
- **Not yet done.** Owner setup of `OPENROUTER_API_KEY` on Northflank, a backend deploy, an authorized app build, and a real generation checked for quality and cost. Dark theme and VoiceOver order in the sheet weren't checked.

### Reading context and audit fix deployed, 28 October 2026

- **Secret (reported).** In the Northflank UI the owner added `OPENROUTER_API_KEY` to `reader-api`'s runtime variables and saved it. The agent only opened the page and switched it to edit mode; it never typed or read the value. `READING_CONTEXT_MODEL` and `READING_CONTEXT_DAILY_LIMIT` are unset, so the defaults apply (`google/gemini-3.8-flash`, 30 a day).
- **Deploy (reported, from Northflank).** With the owner's authorization, build `festive-grip-2837` of `99d4a1f` (#62, on top of #63) was started manually from the Commits page. It succeeded and was deployed to `reader-api` by the existing deploy-on-build setting. The service shows Running 1/1 on `99d4a1f`, "Up 6 minutes, 0 restarts". The health-probe status wasn't read separately in the UI.
- **Live checks (tested, 14:10–14:14 UTC).**
  - `/health` 200, anonymous `/v1/library` 401, and OAuth discovery 200.
  - Anonymous `GET /v1/features` and `POST /v1/items/:id/context` both returned 401. The old build would have answered 404, so the new routes are live.
  - `/health` returned 200 on all 12 checks, one every 15 seconds.
- **Inference, not measured.** `main.ts` awaits `migrate` before listening, so a 200 from `/health` implies the schema version 3 migration completed.
- **Not yet verified:**
  - `/v1/features` returning `reading_context: true` for the owner's app session. This depends on the production `OWNER_EMAIL` matching the signed-in account.
  - A real generated note's quality, latency and cost.
  - The app side, which needs an authorized TestFlight build.

### PageStash 0.5.0 release, 28 October 2026

- **Change.** Ships owner-only Reading Context (#62) to the owner's iPhone through internal TestFlight, authorized by the owner. It bumps the version to 0.5.0 (build 13) in `scripts/generate-project.py`, with `project.pbxproj` regenerated.
  - The backend it needs is already deployed: `99d4a1f` (Northflank `festive-grip-2837`), with `OPENROUTER_API_KEY` set. See the deploy entry above.
- **Checks (tested, on the release branch):** ReaderCore 45 tests pass, and the unsigned device and simulator builds succeed. In CI on `e25a61f`, the native presentation tests pass 18/18 and every job succeeds.
- **Independent review of `e25a61f` (Opus 5.5): APPROVE.** It confirmed that the project changes only the version and build, and that no cryptography was added under `ios/`.
- **Release (tested).**
  - #65 merged as `3312fbb`.
  - `scripts/upload-testflight.sh`, run from a clean worktree at `3312fbb` (`origin/main`), archived and exported successfully: "Uploaded PageStash 0.5.0 (13) from 3312fbb for internal TestFlight testing."
  - The tag `v0.5.0` and the [GitHub Release](https://github.com/akhilvuputuri/PageStash/releases/tag/v0.5.0) point at `3312fbb`.
  - Build 13 is the first upload carrying #61's `ITSAppUsesNonExemptEncryption = NO`, so it should skip Missing Compliance.
- **Not yet verified:**
  - App Store Connect processing. The agent's browser wasn't signed in to App Store Connect.
  - Installation from TestFlight on the iPhone.
  - A real Reading Context note.

### Reading context: background notes, header button and generation fix, 29 October 2026

- **Report (reported).** On 0.5.0 (13) the owner couldn't generate a note. They asked for notes to be written when an article is saved, for older articles to be backfilled, and for a button under the title that shows the note straight away.
- **Likely cause (hypothesis, not confirmed).** The server returned its generic 502 without logging why. Reading the code against OpenRouter's provider list points to:
  - Gemini 3.8 Flash reasons before answering, and its reasoning counts against `max_tokens`. With 1,200 tokens it can return an empty or cut-off answer that fails validation.
  - Less likely: `data_collection: deny` leaves only Vertex endpoints, and some showed degraded on 29 October.
- **Change.**
  - The request sets low reasoning effort, excludes reasoning from the reply, and allows 4,000 output tokens. Each failure now logs one line with a fixed category, the status and OpenRouter's error code or the finish reason, never a provider message or content.
  - A background worker writes missing notes for the owner's articles, newest first, one at a time. It wakes when an import publishes content and backfills older articles. Failures back off an hour per attempt and stop after three. It has its own daily cap (`READING_CONTEXT_BACKGROUND_DAILY_LIMIT`, default 300), apart from the owner's 30.
  - Saving a note bumps the item's revision. `GET /v1/library` carries `reading_context`, and the phone stores it for offline use, keeping a newer one made on the device.
  - In the app, a **Reading Context** button sits under the title. The sheet's empty state says a note is on its way, with **Generate Now**. The menu item stays.
  - Additive schema version 4: `context_usage.background`, `context_failures` and `items.activity_revision`.
- **Independent review of `d5bcb51` (Opus 5.5): REQUEST CHANGES.** All of the following are addressed:
  - Blocking: saving a note bumped the sync revision, which reordered the "newest finished first" history and marked notes stale. History now orders by `activity_revision`, which a note save keeps.
  - Blocking: billed empty answers were refunded, so the cap didn't bound spending. Only unbilled calls are refunded now.
  - Blocking: provider-wide failures used up every item's three attempts. They now pause all background work instead.
  - Logs carry codes, not provider messages. Failures are classified as `bad_body`, `truncated` and so on.
  - The worker keeps going while the owner's request runs, and an owner request that joins a run stopped at the background cap falls back to the owner's own budget.
  - The header button is sized for large text, and its label reads "Reading Context".
  - Briefs get honest empty-state copy.
  - A note the app can't decode no longer fails the library page.
  - Background work is limited to the owner.
- **Delta review of `95a3035` (Opus 5.5): REQUEST CHANGES.** All addressed:
  - Blocking: an article failing provider-wide again and again was retried hourly and held back every older one. A repeat after a pause now counts as its own attempt.
  - A 403 counts per item.
  - Two owner requests joining one capped background run no longer start two runs.
  - `activity_revision` is left out of the sync payload, and re-saving a trashed link clears it.
  - The docs wording is updated.
- **Checks (tested).**
  - Backend: `npm run check`, `npm test` (46 passed, 8 new for the request body, background order and eligibility, caps, billed and unbilled failures, the outage pause, a stuck article, history order and sync), `npm run build`, and `npm audit` with 0 vulnerabilities.
  - iOS: `swift test` (47 passed, 2 new for synced notes and a malformed note), and the unsigned device and preview simulator builds.
  - Simulator, with the preview identifier and synthetic store: the header button shows under the title, one tap opens the saved note, and it wraps cleanly at the largest accessibility text size. An unsupported "✦" glyph was removed after the first check.
- **Not yet verified.**
  - A real generation against OpenRouter, including whether the change fixes the report. The new failure log line will show the cause if it doesn't.
  - Backfill cost and pace against the owner's library.
  - A backend deploy and an app release, which need the owner's authorization.

### Reading context: a generous output cap and recorded usage, 29 October 2026

- **Request (reported).** The owner asked to start the output cap much higher, measure what notes really use, and lower it afterwards.
- **Change.**
  - `READING_CONTEXT_MAX_TOKENS` (default 16,000, allowed from 1,000 to 64,000) replaces the fixed 4,000. Only generated tokens are billed, so the cap is a runaway guard. At Gemini 3.8 Flash's standard output price ($3.75 per million tokens), a call that used all 16,000 tokens would cost about $0.06, plus roughly 10,000 to 15,000 input tokens.
  - OpenRouter returns usage on every response. Each saved note stores prompt, completion and reasoning tokens, the reported cost and the finish reason in `reading_contexts.usage` (additive schema version 5). Timed-out calls are billed but return no usage, so they show only in the failure log.
  - Each generation logs a "Reading context generated" line with those numbers only. Failures log them too when the provider returned them.
  - ARCHITECTURE gives a query for sizing the cap.
- **Independent review of `462ee1f` (Opus 5.5): REQUEST CHANGES.** All addressed:
  - Blocking: a finish reason without a usage block skipped the type check and the 40-character clip, and the empty-answer detail wasn't clipped. Both are clipped now, with tests.
  - The worst-case cost was given at the flex price; it's corrected to standard.
  - The docs say usage is returned on every response, and that timeouts are missing from the recorded usage.
  - Also fixed: the doc bullets' placement, a duplicate comment and a redundant log merge.
- **Checks (tested).** `npm run check`, `npm test` (47 passed: the request and cap test was updated, and one new test covers usage parsing, clipping and storage), `npm run build`, and `npm audit` with 0 vulnerabilities.
- **Not yet verified.** Real usage figures, which will come from the first deployed notes.

### Background reading context deployed, and generation confirmed, 29 October 2026

- **Deploy (reported, from Northflank).** With the owner's authorization, build `married-grass-6826` of `1489841` (#67 and #68) was started manually from the Commits page and deployed by the existing deploy-on-build setting. Deployment `reader-api-55d57d78f6` shows Running 1/1, 1/1 health checks passing, 0 restarts.
- **Live checks (tested, 02:52 UTC).** `/health` 200, anonymous `/v1/library` 401, anonymous `/v1/features` 401, and OAuth discovery 200.
- **Generation works (measured, from the Northflank logs).**
  - The background worker started on deploy. In its first two minutes it logged 11 "Reading context generated" lines and no failures, about one every 11 seconds.
  - Every call finished with `stop`.
  - Input was 1,329–6,257 tokens and output 104–372 tokens. OpenRouter reported 0 reasoning tokens.
  - Reported cost was $0.0014–$0.0057 a note, about $0.0035 on average. At that rate the 300-a-day background cap is about $1 a day at most.
  - The 0.5.0 failure had been put down to reasoning using up the old 1,200-token cap. With low effort it now reports 0 reasoning tokens. That is consistent with the hypothesis but doesn't prove it.
- **Cap sizing (hypothesis).** The largest output so far is about 2% of the 16,000 cap, so it can come down once a few days of usage are in.

### PageStash 0.5.1 release, 29 October 2026

- **Change.** Ships the reworked Reading Context (#67) to the owner's iPhone through internal TestFlight, authorized by the owner. Its backend is already deployed: `1489841`, Northflank `married-grass-6826` (see above).
  - A **Reading Context** button under the title opens the note in one tap.
  - Notes synced with the library open offline.
  - The empty state offers **Generate Now**.
  - The version goes to 0.5.1 (build 14) in `scripts/generate-project.py`, with `project.pbxproj` regenerated.
- **Checks (tested, on the release branch):** ReaderCore 47 tests pass, and the unsigned device and simulator builds succeed. Native presentation tests run in CI.

### Xcode Cloud for internal TestFlight uploads, 12 November 2026

- **Why (reported).** On 29 October the local upload of 0.5.1 (14) failed at export with "exportArchive Failed to Use Accounts": Xcode's saved credential in the keychain had lost its username. The owner asked to move uploads to Xcode Cloud, which the Apple Developer Program includes (25 compute hours a month).
- **Change.**
  - `ios/ci_scripts/ci_post_clone.sh` refuses to archive unless the build was started by a tag `vX.Y.Z` equal to the app version, the tagged commit is on `main`, the committed project matches the generator, and Xcode Cloud's build number is at least `BUILD`. Outside Xcode Cloud it runs only the project check.
  - `ios/ci_scripts/ci_post_xcodebuild.sh` prints the result for the release record.
  - `scripts/generate-project.py` now runs on Xcode's bundled Python 3.9. Four f-strings needed 3.12. Only quote characters changed.
  - `DEPLOYMENT.md` section 3 and `AGENTS.md` describe the new order: merge the release PR, push the owner-authorized tag, and Xcode Cloud uploads to internal TestFlight only. The local script stays as the fallback.
  - CI syntax-checks both scripts and runs the project check with Xcode's Python.
- **Checks (tested, locally with simulated Xcode Cloud variables).**
  - The guard passes for `v0.5.1` on main with build 14, including from a shallow clone.
  - It refuses a wrong or missing tag, a commit not on main, a build number below `BUILD`, a modified project (which it puts back unchanged) and a missing `python3`.
  - Regenerating with Python 3.9.6 leaves the committed project byte-identical.
- **Independent review of `e53c758` (Opus 5.5): REQUEST CHANGES.** All addressed:
  - Blocking: the docs said to tag the release PR's merge commit. For 0.5.1 that is `91c728e`, which has no scripts, so Xcode Cloud would have uploaded it unchecked. The docs now say which commit to tag and that the guard only protects commits containing `ios/ci_scripts`.
  - Blocking: this entry was missing.
  - The restore step no longer copies back a partial backup, and it handles signals in other shells.
  - The fetch can't wait on a credential prompt.
  - The release checks run when any Xcode Cloud variable is set, not only when `CI_XCODE_CLOUD` is exactly `TRUE`.
  - Three doc labels are corrected, and the build-number floor is described as project policy.
- **Not verified.** Any real Xcode Cloud build. The workflow doesn't exist yet; the owner creates it (DEPLOYMENT.md step 6). The full list is at the end of DEPLOYMENT.md section 3.

### Articles for Siri, Shortcuts and Spotlight, 12 November 2026

- **Request (reported).** The owner asked to integrate Siri and Apple Intelligence. The first pass was built on Xcode 26.3. After the owner installed Xcode 27.2 on 12 November, a second pass added what the iOS 27 SDK offers.
- **Change.**
  - `ArticleEntity` and its query make saved articles available to Siri, Shortcuts and Spotlight: lookup by ID, suggestions, and search over titles and downloaded text. On iOS 18 and later the entity is linked to the existing Spotlight items.
  - New intents: Open Article, What to Read Next, Get Reading Context (spoken, labelled AI-generated, never generates) and Mark Done Reading (same Undo as the app). Continue Reading and Save Link are unchanged. There are 6 App Shortcuts.
  - The reader marks the open article as the current activity. On iOS 18.4 and later it also annotates the reader and Library rows with the entity, so "this article" can resolve.
  - iOS 27: `SearchLibraryIntent` adopts the `system.searchInApp` schema, so Siri can search the Library without a set phrase.
  - Opened, finished and saved articles are donated to the system, and sign-out deletes those donations.
  - Spotlight items now carry author, site and the first 4,000 characters of downloaded text.
- **Not adopted, with reasons.**
  - `system.open`: it can't coexist with the `OpenIntent` that Spotlight needs on iOS 18 to 26.
  - `browser.readingListItem`: it needs a second entity type, and briefs have no link.
  - The books and reader schemas describe purchased books and paged documents.
- **Compatibility.** The deployment target stays iOS 17. iOS 27 symbols sit inside `#if compiler(>=6.4)` and `@available(iOS 27.0, *)`; iOS 18 symbols have availability checks. CI still compiles with Xcode 16.4.
- **Checks (tested, Xcode 27.2, after merging main at `3518cdd`).**
  - ReaderCore: `swift test` passes 53 tests, 6 of them new (57 after the review fixes below).
  - The unsigned device build and the simulator build both succeed.
  - The built app's intent metadata lists the 7 intents, the entity, the schema and 6 shortcuts.
  - The Xcode 16.4 path was approximated by typechecking with the iOS 27 blocks compiled out.
- **Independent review of `ed1b2f5` (Opus 5.5): APPROVE**, with non-blocking findings. All were addressed before merge:
  - Spotlight indexing is now incremental (`SpotlightSync` in ReaderCore). It keeps a per-article signature, indexes only new or changed articles, reads only their excerpts and does so off the main actor, and deletes removed articles by identifier. Before, every finished download re-read and re-indexed the whole library on the main actor. The one-off `v3` full re-index is kept.
  - Index runs are serialized: one runs at a time, a request during a run gets exactly one more run, and each run checks the sign-out generation after every wait. Overlapping runs can no longer leave a trashed or deleted article, or its text, in Spotlight. The plan, record and gate logic is unit tested.
  - An article that leaves the index (deleted, trashed, purged or removed by sync) has its donations deleted with `deleteDonations(matching: .entityIdentifier(_:))`. That predicate is iOS 16, so it needs no gate.
  - `authenticationPolicy = .requiresAuthentication` is set on Mark Done Reading, Get Reading Context, What to Read Next (it speaks a title) and Save Link (it writes to the account). Open Article, Continue Reading and Search Library open the app, which needs an unlock anyway.
  - "This article" now means the reader's article only while the app is in the foreground. With the reader left open in the background, Mark Done Reading names the article and confirms first (iOS 18; on iOS 17 it asks which article), and Get Reading Context asks which article.
  - The iOS 18 `system.search` schema is not adopted, and the reason is documented. Xcode 27.2 accepted it beside `searchInApp` (measured), but Xcode 16.4 needs a spelling that can't be checked locally, and on iOS 27 it would leave a second, deprecated search.
  - A Siri search request is consumed per step, so a Library view recreated within 15 seconds doesn't apply it again.
  - README: the current activity is advertised on every iOS version; only its entity identifier needs iOS 18.2.
  - Checks after the fixes (tested, Xcode 27.2): ReaderCore `swift test` passes 57 tests. The unsigned device build, the simulator build and the simulator build-for-testing succeed with no new warnings. The intent metadata shows the new authentication policies. With the iOS 27 blocks compiled out, the typecheck is clean.
- **Delta review of `dc293b6` (Opus 5.5): REQUEST CHANGES, addressed:**
  - Blocking: the Spotlight record was saved only after a write returned. A kill during that wait could leave an article indexed that a later trash or delete never removed. The record is now written ahead: the plan's articles are saved under an empty signature before any write, including the first full upsert after a version change, and their real signatures after success. Pure tests cover the write-ahead record and removing a pending article that has left the library.
  - `CSSearchableIndexDelegate` (both required methods, checked in the iOS 27.2 SDK header) re-runs indexing when Spotlight asks to rebuild all items or given ones while the app runs. It needs no Info.plist entry. Requests while the app isn't running would need an index extension, which is recorded as a known limit.
  - ARCHITECTURE now names `requestConfirmation(dialog:)`, as the code calls it.
  - Checks (tested, Xcode 27.2): ReaderCore `swift test` passes 58 tests. The unsigned device build and the simulator build succeed with no new warnings.
- **Not verified.**
  - Anything with real Siri, Spotlight or Shortcuts on a device.
  - The new native tests, which run only in CI.
  - The app on an iOS 27 simulator. Only the iOS 26.3 runtime is installed.

### Reading Context on the device with Apple Intelligence, 12 November 2026

- **Request (reported).** The owner asked to use Apple's built-in models for PageStash's AI features in place of the paid server model, and to push the on-device model as far as it goes. The first pass was built on Xcode 26.3, and the second on Xcode 27.2 after the owner updated on 12 November.
- **Change.**
  - Reading Context is written on the iPhone with Apple's on-device model (FoundationModels, iOS 26 and later), for any signed-in user whose device supports it. Nothing is sent anywhere. The note's model label is `apple-on-device`.
  - Long articles are condensed in parts and then combined. On iOS 26.4 and later, budgets come from the model's real context size and token counts. Otherwise they come from an estimate and a 4,096-token window.
  - The sheet adds Key Points and "Ask About This Article", answered from the article's text.
  - Notes are written ahead of time: for the article opened in the reader, and for up to 3 of the newest unread downloaded articles per foreground visit. This is skipped in Low Power Mode and in preview mode.
  - An on-device note is never replaced by a server note for the same content. Server notes still show for the owner when the device can't run the model.
  - iOS 27: an opt-in Settings switch, off by default, lets long articles go to Apple's Private Cloud Compute model (32,768-token window). It is used only when the reader opens Reading Context or asks a question. Notes and answers say when the cloud produced them, and any failure falls back to the device.
  - PCC needs the `com.apple.developer.private-cloud-compute` entitlement, which the app doesn't have. The app reads its own code signature and offers the switch only when the entitlement is present. No entitlement, capability or signing change is in this work.
- **Compatibility.** The deployment target stays iOS 17. All FoundationModels code is in `AppleModel.swift` inside `#if canImport(FoundationModels)`. iOS 27 symbols are also inside `#if compiler(>=6.4)`.
- **Checks (tested, Xcode 27.2, after merging main at `3f1511e`).**
  - ReaderCore: `swift test` passes 98 tests after the review fixes below (94 before).
  - The unsigned device build and the preview simulator build both succeed.
  - The preview build launches on the iPhone 17 / iOS 27.2 simulator and shows the Library.
- **Measured on this Mac (macOS 27.2.1).** `PrivateCloudComputeLanguageModel().contextSize` reads 32,768 from an unentitled tool, which reports unavailable and throws on use.
- **Not verified.**
  - Anything against the real on-device model. Apple Intelligence reported `modelNotReady` on this Mac for the whole session, so prompts, part sizes, parsing and answer quality are untested. A harness with a synthetic corpus is ready outside the repo.
  - Private Cloud Compute, entirely.
  - The sheet on a simulator or device after these changes.
- **Owner steps for PCC.** Enrol in the App Store Small Business Program. Request the managed entitlement with Apple's form. Then authorize adding the capability.
- **Independent review of `0068dde` (Opus 5.5): APPROVE**, with non-blocking findings, all fixed in the follow-up commit:
  - **One job at a time.** Quiet work could start a second model run before the first recorded its job. The job and task are now recorded synchronously when work starts, and `canRunQuietly` checks both.
  - **Joining a quiet job.** When an explicit request joins a quiet job that left a long article for the private cloud, it now writes the note itself instead of showing an error.
  - **Cancellation.** A cancelled job is a pause, even if FoundationModels throws its own error, and pipeline steps check for cancellation.
  - **Thermal state.** A change to serious or critical stops a running quiet job.
  - **Universal-binary parsing.** Overflowing or huge `fat_arch_64` offsets are skipped instead of trapping (test added).
  - **Fallback recorded on the note.** It is now saved in an optional `cloudFallback` field, so after a relaunch a note written after a cloud attempt doesn't claim nothing was sent. Older notes and server notes still decode (test added).
  - **Owner copy.** For accounts that also have server notes, the empty-state copy says server notes send articles to OpenRouter.
  - **Get Reading Context.** It uses the same rule as the reader's button, so Siri reads on-device notes for any account. It still never generates.
  - **Docs on gating.** They now say `contextSize` and `tokenCount` are probably in the Xcode 26.4 SDK. They stay behind `compiler(>=6.4)`, so an Xcode 26.x build uses 4,096 and the estimate.
  - **Preview mode.** The sheet doesn't write a note on opening.
  - **Cheaper button check.** `showsReadingContext` uses a cheap saved-note check.
  - **Part notes.** They are budgeted to always fit the combining call, including CJK text (test added).
  - **Chunking.** It runs in one linear pass (test added on a 1.3 MB unpunctuated paragraph).
- Independent delta review of `37d9dfb` (Opus 5.5): REQUEST CHANGES. The new word splitter trapped when the token limit was crossed on a whitespace character (an invalid range). Fixed by starting the next piece after the whitespace; a test sweeps limits 1–40 over the reviewer's inputs through both `wordPieces` and `chunks`. `swift test` now passes 99 tests.

### Release 0.6.0 (build floor 15) and Xcode Cloud workflow setup (12 November 2026)

- **Version.** `MARKETING_VERSION, BUILD` is `0.6.0`, `15`; the project was regenerated with `/usr/bin/python3 scripts/generate-project.py`. 0.6.0 carries the Xcode Cloud release scripts, Siri and App Intents, and on-device Reading Context.
- **0.5.1 was never tagged.** Whether the owner's Organizer upload of 0.5.1 (14) reached App Store Connect was not confirmed, so the floor moves to 15 either way.
- **Xcode Cloud workflow "Default" (configured in App Store Connect on 12 November 2026, with the owner's go-ahead).**
  - Start conditions: Tag Changes for tags beginning with `v`, and Manual Start. The onboarding default "Branch Changes: main" was removed.
  - Action: Archive, iOS, scheme `OfflineReader`, Distribution Preparation "TestFlight (Internal Testing Only)". The onboarding default Build action was removed.
  - Post-action: TestFlight Internal Testing, artifact "Archive - iOS", group "Owner" (1 member). No external testing.
  - Environment: Xcode "Latest Release" (27.2 at setup), Clean on. Settings > Build Number: Next Build Number 15.
- **Measured.** Xcode Cloud build 1 (manual start, `main` at `3f1511e`, the onboarding Build action) succeeded, so the clone and `ci_post_clone.sh` project check run in real Xcode Cloud.
- **Not yet observed.** An archive, the release checks in `ci_post_clone.sh` under real Xcode Cloud variables, the upload, and delivery to the "Owner" group. The `v0.6.0` tag build is their first run; its result is recorded after it finishes.
- **Result (12 November 2026).** PR 73 merged as `a63584e`; `v0.6.0` was pushed on that commit with the owner's go-ahead. Xcode Cloud started build 15 from the tag ("Code push"), queued 37 s, ran 7 minutes (2 minutes of usage) on Xcode 27.2. App Store Connect shows "Archive - iOS: Succeeded" (5 warnings) and "TestFlight Internal Testing - iOS: Succeeded".
  - **Inferred, not read.** The build logs were not opened. That `ci_post_clone.sh` ran its release checks in build 15, and its project check in build 1, is inferred from the builds' outcomes, not from the log lines.
  - **Not yet verified.** The TestFlight build record (0.6.0, build 15, processed, in the "Owner" group) and the install on the owner's iPhone. The GitHub Release for `v0.6.0` waits for those. The warnings were not reviewed.
  - Since the upload was accepted with the counter and `BUILD` both at 15, this run does not show whether Xcode Cloud applies its number to the Share and Widget extensions.

### One-tap saving in the share extension (13 November 2026)

- **Change.** With exactly one shared link and a usable saved session, the share sheet now saves as soon as it appears; there is no Save or Done tap. It shows the page host (and the title when the share supplies one) and one status line with a symbol: "Saving…", "Saved", "Already saved", "Saved offline, will send later" (or "Kept on this iPhone, will send later" when the server asked to try later), "Saved, but it couldn't be prepared" (Check Imports), "Couldn't save" with Retry, or "Open PageStash and sign in again". After "Saved" the sheet closes about 1 s later (1.8 s for the queued wording, 2.5 s longer with VoiceOver running). Problems stay on screen. Each status and notice is announced to VoiceOver. Several shared links keep the picker, and choosing one saves it. No session, or a session the queue no longer accepts, shows a short "Open PageStash and sign in" notice and sends nothing.
- **Removed.** The "Destination" section with the raw server URL, the full link, and the long footnote. The tint is now the shared theme accent (`ThemeTokens`, following light/dark and Increase Contrast) instead of a hard-coded RGB. The extension now compiles `ReaderTheme.swift` (one line in `scripts/generate-project.py`, project regenerated); the extension can't read the app's Sepia choice, so it follows the system light/dark setting.
- **Cancel.** An automatic save shows "Saving…" for 0.6 s before it queues anything; Cancel in that time cancels the task on the main actor, so nothing is stored or sent. Once the link is queued the button reads Done, because closing then keeps the queued link.
- **Safety kept.** One operation key per share, reused by every send. A failed network send stays queued on the device with that key, and the app sends it later (the sheet shows no Retry for it). Retry after a server rejection requeues the same record with the same key. The App Group queue, credential generation fencing and logout-during-submission handling are unchanged (`ShareServices.deliver`, `SharedSaveStore`). No credentials are copied.
- **Decision logic.** `ios/ShareSupport/ShareFlow.swift`: auto-save or ask, status wording, dismiss delay, title extraction.
- **Tested (13 November 2026, Xcode 27.2; native tests on the iPhone 17 Pro simulator, iOS 26.3.1, and again after formatting on the iPhone 18 Pro simulator, iOS 27.2).** `swift test` in `ios/ReaderCore`: 99 tests, 0 failures. Native `OfflineReader` scheme tests: 29 passed, 0 failed, 0 skipped, including 8 new `ShareFlowTests` (decision, wording, dismissal, title, cancel during the grace period queues nothing, signed-out or replaced session sends nothing, Retry after rejection resends the same key, logout during submission asks to sign in) and the 4 existing `ShareSaveTests` (2 updated for the new flow). Unsigned generic iOS device and generic simulator builds of `OfflineReader` (embedding `ReaderShare.appex`) succeeded with no warnings in the share files. `sh ios/ci_scripts/ci_post_clone.sh`: project matches the generator. The iOS 26.3.1 simulator runtime has since been removed from this Mac at the owner's request (which is why the simulator set changed during the work), so the iOS 27.2 run is the reproducible one.
- **Not verified.** Real sharing from Safari and Chrome on an iPhone, including whether they supply a page title; the auto-dismiss and VoiceOver announcements on a device; compilation with CI's Xcode 16.4 (only Xcode 27.2 was available locally; the new APIs used, `AccessibilityNotification.Announcement` and `Task.sleep(for:)`, are iOS 17 and iOS 16). No independent review yet.
- **Review follow-up (13 November 2026).** Independent review of `3ca721e` (Opus 5.5): APPROVE, with non-blocking findings, addressed in a follow-up commit.
  - A single link found inside shared text (no URL attachment) no longer saves automatically: the sheet shows it as one row with the full link, and one tap saves it through the same path as the picker. `ShareFlow.start(…, fromText:)` decides this.
  - Picker links truncate in the middle, so two long links on one site stay distinguishable. The title and the server's reason are no longer cut at three lines at accessibility text sizes.
  - Moving VoiceOver focus to the status row was not added: the sheet already posts an announcement, and moving focus as well risks the two interrupting each other. That needs tuning on a device first.
  - **Tested.** Native tests: 31 passed, 0 failed, 0 skipped (iPhone 18 Pro simulator, iOS 27.2), including 2 new tests for text-detected links. `swift test`: 99 tests, 0 failures. Unsigned generic device and simulator builds succeeded. The project matches the generator.

![Synthetic one-tap share saved](images/share-one-tap-saved.png)

![Synthetic one-tap share saved offline](images/share-one-tap-offline.png)

### Backend import robustness and failure visibility (13 November 2026)

Branch `fix/backend-import-fixes`, code commit `5c4e4e3` on `origin/main` `06f91c9`. **Not deployed.** Production still runs the earlier backend; nothing here was checked against a live site or the production database.

- **Failure visibility.** Each import now logs one line: `Import finished` or `Import failed`, then JSON with the item ID, kind, attempt, outcome (`ready`, `retry`, `failed`, `abandoned`, `superseded`), the stage it reached (`dns`, `fetch`, `redirect`, `extract`, `images`, `upload`, `publish`), a fixed code, the error's class name and `code` (for example `ECONNRESET`), the HTTP status, wire and decompressed bytes, encoding, charset, redirects, element count, image counts, milliseconds per stage and in total, and the retry wait. It never logs a URL, host, body, title, error message or credential: messages such as `getaddrinfo ENOTFOUND host` name the site. The receipt's existing `error` field now says why in short words: "The site took too long to respond.", "That domain couldn't be found.", "The site's security certificate couldn't be verified.", "The connection to the site failed.", "The site refused access (HTTP 403). It may require signing in or block automated readers." and so on; unknown and storage errors keep "Import could not complete. Retry from Imports." Unexpected HTTP 500s log the method, route pattern (never the URL), error class and code; worker-cycle failures log class and code. No `error_code` column was added: library sync spreads whole `items` rows into its payload, so a new column would change what the app receives; the log line carries the code instead.
- **Charset.** Pages decode from a byte-order mark, then the Content-Type charset, then a `<meta charset>` or `http-equiv` declaration in the first 4 KB, else UTF-8, with a non-fatal `TextDecoder` (UTF-16 meta labels mean UTF-8, as in browsers).
- **Fetching.** Requests send `Accept`, `Accept-Language: en-US,en;q=0.9,*;q=0.5` and the User-Agent `Mozilla/5.0 (compatible; PageStash/1.0; personal read-later)`, which names the product and imitates no browser build. Responses may be gzip or Brotli; the 3 MB page and 5 MB image caps apply to both the bytes on the wire and the decompressed bytes, and decompression stops at the cap. Each hop (DNS, connection, headers, body) gets 15 s within a 30 s ceiling for a page (10 s and 15 s for an image), replacing one 15 s total; all images together get 120 s, after which the rest are marked unavailable. The per-hop DNS check, address pinning, port rule and redirect limit are unchanged. The element limit (20,000) no longer counts text inside `<script>` and `<style>`, counts elements inside `<svg>` against a separate 60,000 limit, and scans without building a match array; SVG is removed from Readability's copy so its own element count matches.
- **Retries.** Retryable failures (network, timeout, 5xx, 408, 429, and unknown errors as before) wait about 30 s, 5 minutes, then 30 minutes. That makes four attempts instead of three 30 s apart, so the crash guard now keeps a job as a bookmark after four claims. A TLS certificate failure ends the import at once.
- **Library cap.** The 1,000-item cap now counts only items in Library: not archived and not in Trash. Archived items are the owner's Done reading, so counting them would block saving after 1,000 finished articles; trashed items are purged after 30 days. The 50-import queue cap is unchanged and the error text is unchanged (the iOS tests quote it). Storage is therefore no longer bounded by item count; provider quotas and alerts (DEPLOYMENT.md) remain the bound. Restoring from Archive or Trash is not checked against the cap.
- **Direction.** Reader HTML gets `dir="rtl"` or `dir="ltr"` from Readability's article direction, else the page's `<html>` or `<body>` `dir`, and the blockquote rule uses logical properties so the border is on the reading side.
- **Checks (tested, locally, Node 22, PGlite in-memory database).** `npm ci`, `npm run check`, `npm test` (61 tests, 61 pass, 0 fail; 47 before), `npm run build` and `npm audit --omit=dev --audit-level=high` (0 vulnerabilities). There is no lint script. New tests in `backend/tests/import-robustness.test.ts`: gzip and Brotli bombs stop at the cap, including one streamed over a local HTTP server; Shift_JIS, windows-1252 and meta-declared charsets, through extraction too; element counting with scripts, styles and a 30,000-element SVG sprite; error and status mapping; the backoff schedule; the log line carries no URL, host or message; a TLS failure is terminal; the library cap ignores archived and trashed items while the queue cap holds; and the 500 log. The bounded-retry test now checks each wait.
- **Not verified.** Real sites (whether the new headers or User-Agent change any site's response, real gzip/Brotli responses through the pinned socket, real Shift_JIS pages), the log lines in Northflank, and behaviour under a real DNS or TLS failure. `safeFetch` itself cannot reach a local test server, because its public-address check rejects loopback, so the decompression path is tested through `readBody`.
- **Deploy needs.** No new environment variables and no schema change. The reader HTML change applies only to articles prepared after deploy.
- **Independent review of `d41735b` (Opus 5.5): REQUEST CHANGES.** Fixed in the follow-up commit on the same branch, still not deployed:
  - **Element-count bypass (blocking).** The raw-text skipping could be fooled by `<!--<script>-->`, a `<script>` inside a quoted attribute, and `<svg><style>` or `<svg><script>`, letting a 2 MB page build about 700,000 parser nodes (the reviewer measured 2.9 GB RSS). Now a context-free count of every `<` followed by a letter is capped at 40,000 (`TAG_LIMIT`); that cap, not the readable count, bounds memory. Measured locally (Node 22, a page of empty `<p>` parsed by JSDOM plus Readability's copy): +93 MB RSS at 20,000 elements, +229 MB at 50,000, +360 MB at 80,000 and +460 MB at 100,000, about 4.5 KB each, so 40,000 stays near 180 MB above the process baseline in a 512 MB container. The 20,000 readable count now skips comments (including `<!-->`) and quoted attribute values, skips script and style text only outside SVG, and no longer has a separate SVG limit, which the hard cap replaces (an unclosed `<svg>` is covered by it). Readability's own "Aborting parsing document" error is now a permanent `too_many_elements` failure, never retried.
  - **Quadratic scan (blocking).** The tag regular expression backtracked on input with no `>` (the reviewer measured 45 s on 200,000 characters). It is replaced by a linear hand scanner using `indexOf`; 3 MB inputs of `<a` repeated, `<a-a-a…` and an unclosed quoted attribute scan in about 30 ms together (tested, bound 2 s each).
  - **Brotli errors.** Brotli decoder errors such as `ERR__ERROR_FORMAT_PADDING_2` now map to `bad_encoding` (tested).
  - **Log after the update.** The failure line is written after the lease-guarded update and says `superseded` when no row changed (the lease was lost or the item deleted); the deleted-before-start path logs too.
  - **Queue time.** Under the new backoff a failing import can stay queued for about 35 minutes before it becomes a failed import, and it counts toward the 50-import queue cap during that time.
  - **Checks (tested).** `npm run check` passes; `npm test` 64 tests, 64 pass, 0 fail. New tests: the five bypass inputs hit the hard cap and fail permanently, abrupt comments, the linear-time inputs, the Readability-throws path and Brotli error mapping.
  - **Measured, not fixed (pre-existing).** Readability is quadratic on pages of many empty paragraphs with little text: 2,500 empty `<p>` took 2.8 s, 5,000 took 10.7 s, 5,000 with 150 characters of text 23.7 s, and 19,900 with no text 211 s through `extract` (with 1,000 characters of text, 5,000 took 3.2 s). A lower readable limit can't fix this without rejecting ordinary pages, because even 2,500 elements take seconds. It blocks the event loop, so health probes could fail during it. A time guard (extraction in a worker thread that is terminated after a deadline) is the proposed fix, in a separate change.

### App fixes from the design and correctness audit (13 November 2026)

Branch `fix/app-fixes` from `main` at `06f91c9`. App and ReaderCore only; the share extension and backend are unchanged.

- **What changed.**
  - **Search.** Every typed word now matches the start of a word, so "progr" finds "programming". `LocalStore.searchExpression` quotes each word as an FTS5 string with a prefix marker, so quotes, `*`, `OR` and `NOT` are searched as text and never run as query syntax; words without letters or digits are skipped. The Library and Archive lists run the search once per change of query or index (after a 150 ms typing pause), not on every render, and gain search scopes (Library, Archive, All) shown while searching, so a Library search can reach archived articles. Without a query each list shows its own items.
  - **Storage full.** When new files would pass the storage limit, the app first removes downloads of archived or finished articles, oldest saved first (`StorageEviction` in ReaderCore; see the review fixes below for the final rules). It never removes the article open in the reader, anything still transferring, or an article being downloaded in the same pass. This removal (`LocalStore.evictDownload`) doesn't pause automatic downloading, unlike Remove Download, so an article moved back to the Library unfinished downloads again. Articles that still don't fit show "Storage full" on the row and in the reader, with Manage Storage opening Settings. Settings adds Remove Downloads of Archived Articles, with a confirmation, and changing the storage limit now syncs so waiting articles can start.
  - **Save sheet.** Save returns once the server accepts the link and the library refreshes in the background, so a sync error no longer shows as a failed save. Save is enabled only for a valid web address (the same check as the share sheet, `SharedLink.validate`, whose normalized link is what is sent), Return submits, and the field is focused on opening. A system Paste button reads the clipboard only when tapped, so iOS shows no paste prompt; it fills the field with the first web link in the pasted text, in reading order, or with the text itself.
  - **Share and links.** The reader's options menu and the Library row's context menu have Share Link, Copy Link and Open Original, for articles with an http(s) source (`ReadingItem.webURL`). Agent briefs without one don't show them.
  - **Reader progress.** The reader's bottom bar shows time left ("N min left", "End of article") over a thin progress bar, fed by the web view's scroll position (published only after a change of at least one percentage point) and the existing reading-time estimate. VoiceOver reads it as "Reading progress" with the percentage and time left. It hides with the bars.
  - **Status line.** Retry shows only for sync and download failures, and every message has a dismiss button (which also forgets a remembered download error). Archive or Move to Library from a row (swipe or context menu) shows an Undo banner like Move to Trash.
  - **Imports.** Retry buttons are borderless, so only the button retries, not a tap anywhere in the row. Failed imports with a source add Open Original.
- **Tested (Xcode 27.2, iOS 27.2 SDK, this Mac).**
  - ReaderCore `swift test`: 104 tests pass (99 before), including the FTS expression builder, prefix matching against a real SQLite index, the eviction order and protection rules, eviction not pausing while Remove Download still pauses, and `webURL`.
  - Unsigned generic iOS device build and generic simulator build (`CODE_SIGNING_ALLOWED=NO`) succeed with no new warnings.
  - The OfflineReader test target on the iPhone 18 Pro / iOS 27.2 simulator only (headless `xcodebuild test`; the iOS 26.3 runtime was removed from this Mac at the owner's request): 24 tests pass, including new checks for the reader's time left, progress steps and search scopes.
  - `PATH=/usr/bin:/bin:/usr/sbin:/sbin sh ios/ci_scripts/ci_post_clone.sh`: the project matches the generator.
- **Not verified.**
  - Compilation with CI's Xcode 16.4 (Swift 6.1, iOS 18.5 SDK); only Xcode 27.2 is installed here. CI on the PR is the check. The iOS 26 toolbar background call is behind `#if compiler(>=6.2)`.
  - Nothing was checked visually or interactively: the search scope bar, the Paste button, the bottom bar's layout at large text sizes and on iOS 17, the storage full states, the Undo banners and VoiceOver reading.
  - Automatic removal with real background transfers and a real full limit, on a simulator or device.
- **Behaviour decisions.** "Oldest" means oldest saved (`captured_at`): the phone keeps no archive date. Finished articles moved back to the Library count as finished. The search scope applies only while there is a query. A sync failure inside Download or Retry Extraction still shows without Retry, because those actions overwrite the message.

- **Independent review of `da7f713` (Opus 5.5): APPROVE**, with non-blocking findings, fixed in the follow-up commit:
  - **Removal that couldn't help.** The plan summed every missing file and, when candidates couldn't cover it, removed them all, so a full library lost its archived downloads on every sync while the new article still didn't fit. `StorageEviction.plan` now replays the queue file by file and removes candidates only when that lets the next file fit (tests for the cannot-help case and for a small file placed after a huge one is skipped).
  - **Manual downloads.** Download Now pins the download (`LocalStore.pinDownload`, a `pinned:` meta flag), and automatic removal skips pinned articles. Remove Download, Done Reading, archiving again, deletion and any removal end the pin; Move to Library keeps it. Settings' bulk removal includes pinned downloads, since the reader asks for it (test added).
  - **Undo.** Articles behind a visible Library Undo banner, the Done Reading Undo, or with edits not yet synced are protected, so Undo never needs a new download.
  - **Trash.** Downloads of articles in Trash are removed first, longest in Trash first. Settings' bulk action leaves Trash alone.
  - **Reader progress.** The reader holds `ReadingProgress` in `@State`, so only the bottom-bar status observes it and scrolling doesn't re-run the reader's body.
  - **Paste.** The first link in reading order, not the alphabetically first (test added).
  - **Settings.** The button and dialog say "archived and finished articles", matching what they remove; the Used figure and count refresh every 2 seconds while Settings is open.
  - **Search.** At most 32 words are searched (test added); a title change runs the search again; closing the search returns the scope to the list's own.
  - **Design.** At accessibility text sizes the time-left words are dropped instead of shrunk, keeping the bar and the VoiceOver value. The Save sheet's hint appears only after a submit attempt, a paste or leaving the field. Copy Link gives a success haptic. Undo and Retry in the status bar are at least 44 points tall.
  - **Wiring test.** `Downloads.enqueue` itself isn't unit-tested: it needs the background `URLSession` and app defaults. The plan now takes the wanted files and protected IDs directly, and a ReaderCore test covers wanted, protected, pinned and busy articles never being removed.
  - **Checks after the fixes (tested, Xcode 27.2).** ReaderCore `swift test`: 109 tests pass. Unsigned generic device and simulator builds succeed with no new warnings. The OfflineReader tests on the iPhone 18 Pro / iOS 27.2 simulator: 25 pass. `ci_post_clone.sh`: the project matches the generator. Still not verified: Xcode 16.4 compilation (CI), every visual and VoiceOver check, closing the search resetting the scope, and removal with real transfers.

### CI runs once per pull request (13 November 2026)

Branch `ci/run-pr-checks-once` from `main` at `1d380b7`. Only `.github/workflows/checks.yml` and this record change.

- **Problem.** The workflow had `on: [push, pull_request]`, so every push to a PR branch started two runs of the same commit, each with a macOS `ios` job. The `pull_request` run is the fuller one: the isolated preview build and its artifact run only there.
- **What changed.**
  - `push` runs only for `main`. `pull_request` is unchanged, so a PR commit gets one run.
  - A `concurrency` group of the workflow name plus the PR number, or the commit SHA for `main`. A new push to a PR cancels the run for its previous commit (`cancel-in-progress` is true only for `pull_request` events). Runs on `main` are never cancelled. The `main` group is per commit, not per ref: with one group for the ref, a second `main` run would wait for the first and GitHub keeps only the newest waiting run in a group, so of three quick merges the middle commit's run would be cancelled.
- **Why the jobs were cancelled (measured from the GitHub API, last 40 runs).** Six `ios` jobs ended `cancelled` with no steps and no runner after waiting 15 to 22 minutes. Each carries the annotation "The job was not acquired by Runner of type hosted even after multiple attempts", and three notices "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."
  - Three were duplicate `push` runs on PR branches: 43271376164 (`c9e209d`), 43271322547 (`abab062`) and 43073710382 (`0068dde`). Their `pull_request` runs on the same commits passed.
  - Not only duplicates: one `main` push run (43267633310, `35ef46a`) and two `pull_request` runs (43267711183 and 43265424999, both `fix/backend-import-fixes`) were cancelled the same way.
  - It isn't a job timeout: the workflow sets no `timeout-minutes` (the default is 360) and the jobs never started. GitHub gave up assigning a hosted macOS runner and cancelled the job itself.
  - Hypothesis, not proven: the account's limit on concurrent macOS jobs made it worse. Around 17:37 UTC on 12 November three pushes within a minute (two PR branches and `main`) queued five `ios` jobs at once; without the duplicates it would have been three.
- **What this doesn't fix.** GitHub's macOS capacity. A single `pull_request` or `main` run can still be cancelled unassigned; re-run it. This change halves the macOS jobs a PR push queues and removes the failed duplicate check.
- **What no longer runs (checked).**
  - Tag pushes. `v0.6.0` started a `push` run (43086061504) on a commit `main` had already checked (43086048950). Nothing depends on it: Xcode Cloud archives release tags, and DEPLOYMENT.md and AGENTS.md name no GitHub run on the tag.
  - Branches without a PR. Open a PR (a draft is enough) to get checks.
  - `main` has no branch protection or rulesets (GitHub API, 13 November 2026), so no required check is tied to a `push` run.
- **Tested.** The workflow file parses as YAML with the expected `on` and `concurrency` values. `actionlint` isn't installed here. This PR's own runs are the check: one `pull_request` run and no `push` run for the branch.
- **Not verified before merge.** That a second push cancels the first PR run, and that the `main` run after merge is not cancelled.

### Extraction in a bounded worker thread (13 November 2026)

Branch `fix/extraction-sandbox`, on `e0ae7f4` (the reviewed head of `fix/backend-import-fixes`). **Not deployed**, not independently reviewed yet. Nothing was checked against a live site or production.

- **Problems (measured, pre-existing on main).** (1) The tag cap counts tokens, not parsed nodes. The HTML parser's adoption-agency algorithm re-creates open formatting elements, so `<p>`, N distinct `<b id=k>`, `</p>`, then M `<p>x</p>` builds about N×M elements from N+3M tags: 5.3 KB built 90,604 elements and used 454 MB of RSS; 17.9 KB (about a million elements) had not finished after 120 s. (2) Readability is roughly quadratic on many empty paragraphs (19,900 took 211 s), blocking the event loop the whole time. **Correction to the entry above:** `TAG_LIMIT` does not bound parser memory. It is a cheap early rejection; the worker limits below are the bound. The comment on `TAG_LIMIT` in `content.ts` now says so.
- **Design.** Fetching stays on the main thread exactly as before (`safeFetch`, its address checks, redirects and byte caps). The main thread checks the MIME type, decodes the bytes and runs the linear tag and element counts, so oversized pages never start a worker. The decoded HTML string and page URL then go to a new `node:worker_threads` Worker, one per extraction (`backend/src/extract-sandbox.ts`), which runs the JSDOM parse, Readability, DOMPurify, barrier detection and the text check (`backend/src/extract-dom.ts`, entry `backend/src/extract-worker.ts`) and returns plain data. Images used to be rewritten in the result DOM between image fetches; now the worker cuts the sanitised HTML at each `<img>` and returns, per image, its `src`, its pre-rendered `<img>` HTML with a placeholder `src`, and its pre-rendered `[Image unavailable…]` paragraph. The main thread fetches and transcodes images with sharp as before and splices in one or the other, so it does no DOM work. Output is byte-for-byte identical to before on three local fixture pages (images saved, failed, over the 20-image limit, no `src`; unsafe and safe links; `lang`, `dir`, site name, tables, code, SVG), compared before and after the change.
- **Outcomes.** Running out of the worker heap (`ERR_WORKER_OUT_OF_MEMORY`) is a terminal `too_complex` failure, "This content is too complex to process. It would need more memory than PageStash allows." Passing the deadline terminates the worker (`worker.terminate()`) and is a terminal `extract_timeout` failure, "This content took too long to process and was stopped." Neither is retried; both go through the existing `Import failed` line (stage `extract`, code, element count; no URL). Errors the page causes inside the worker (`barrier`, `no_article`, Readability's `too_many_elements`) cross back with their codes and messages unchanged. A worker that fails to start, crashes or exits without replying is our failure, not the page's: an `ExtractWorkerError` carrying only a code (for example `ERR_MODULE_NOT_FOUND`), retried like any internal error. Messages of errors from inside the worker are never passed back, only class name and code.
- **Briefs (measured, pre-existing, fixed here).** The API accepts briefs of up to 200,000 characters. Rendered on the main thread, 200,000 newlines took 14 s and 1.9 GB of RSS, and 100,000 lines of `x` took 9 s and 1.4 GB, either of which would exhaust a 512 MB container. Brief rendering now runs in the same worker with the same limits (`briefInWorker`); such a brief fails as `too_complex`. Ordinary briefs render as before.
- **Memory found on the way (measured).** Within one synchronous run, documents that were finished with (closed and unreferenced) stayed live until the next macrotask, and DOMPurify's `removed` list kept the whole purified fragment alive. On a 9,000-element page, heap after GC was 232 MB at the end of the old synchronous sequence. The worker's parse now runs Readability on the parsed document itself instead of a clone (everything barrier detection and `lang`/`dir` need is read first), yields between steps, closes each JSDOM window and clears `removed`; the same page then measured 60 MB after Readability and 29 MB at the end.
- **Limits chosen (measured locally, Node 22.23.4, macOS, a heavily loaded laptop).** `EXTRACT_HEAP_MB = 192` (V8 old generation) and 16 MB young generation, `EXTRACT_DEADLINE_MS = 30_000`, as commented constants; no environment variables.
  - Main process: the compiled server modules with `pg` idle at about 131 MB RSS (`dist/main.js` with the local PGlite database, which production doesn't use, idled at 216 MB).
  - With a 192 MB heap the whole process peaked at 326–375 MB RSS while a hostile page was stopped, and at 188–195 MB for an ordinary article (36 KB). A 256 MB heap peaked at 410–416 MB, too close to 512 MB once requests and image transcoding add to the main process, so 192 MB was chosen.
  - What 192 MB admits: synthetic articles of 1,500–2,500 paragraphs (4,500–7,500 elements, 320–540 KB of text) passed; 3,000 paragraphs (9,000 elements, 650 KB of text, far longer than a real article) passed in two runs and ran out of memory in two others, as GC timing varies near the limit. 6,600 paragraphs (19,800 elements) needed more than 256 MB. Such pages now fail as `too_complex` where before they ran on the main thread, where they would have needed the same memory and risked the whole container.
  - Hostile pages at production limits: the 5.3 KB adoption page stopped as `too_complex` after 2.2–4.4 s; the 17.9 KB one (about a million elements) after 9.3 s; 19,900 empty paragraphs with the full 30 s deadline ran out of memory after 25 s. In every run the main thread's longest timer gap was 11–33 ms (a 10 ms interval timer measuring the main event loop throughout).
  - Deadline: the largest synthetic legitimate pages took 1–3 s here (one outlier 14 s under a load average near 280). 30 s leaves about ten-fold headroom for a smaller production CPU and sits well inside the 10-minute job lease next to the 30 s page fetch and 120 s image budgets.
- **Added latency (measured).** Each extraction now starts a worker and loads jsdom in it. On a 41 KB article, median over 15 warm runs from the compiled build: 70 ms in-thread before, 474 ms through the worker, so about 400 ms more per import (an empty worker starts in about 25 ms; loading jsdom takes about 300 ms; the rest is cold JIT). Node's compile cache (`NODE_COMPILE_CACHE`) did not measurably help, so it isn't used. No pool, as requested.
- **Other JSDOM use (assessed).** `documentText` in `reading-context.ts` parses stored reader HTML on the main thread. That HTML is our own serialised output of a document that already fit inside the worker's limits, and re-parsing a serialisation grows at most linearly (an image placeholder paragraph inside a paragraph splits it), so it stays in-thread; it is synchronous and takes up to some hundreds of milliseconds for the largest stored articles (not measured separately). `sanitize`, `markdownDocument` and `briefDocument` keep their synchronous exports for tests and now live in `extract-dom.ts`, re-exported from `content.ts`.
- **Build and start path (tested).** The worker file resolves next to its caller: `extract-worker.ts` under the test runner, tsx's CLI and `npm run dev`, and `dist/extract-worker.js` after `npm run build`; `tsc` includes it (`src/**/*.ts`) and the Dockerfile copies all of `dist`. The worker inherits Node's flags (that is how it gets tsx's loader) except `--input-type`, which stops a worker script from loading and is set by `node -e`. Tested: the compiled `dist/extract-worker.js` ran the measurements above from plain `node` with no loader; `extract` ran from the compiled build via `node --input-type=module -e` and via `npx tsx`; `node dist/main.js` started locally (development login, PGlite, a throwaway data directory) and `/health` returned 200. No end-to-end import through the running server: `safeFetch` refuses loopback addresses and the checks must not reach the network.
- **Checks (tested, locally).** `npm ci`; `npm run check`; `npm test` 71 tests, 71 pass, 0 fail (64 before; about 19 s of wall time instead of about 4 s, because every extraction in the tests now starts a worker); `npm run build`; `npm audit --omit=dev --audit-level=high`, 0 vulnerabilities. New tests in `backend/tests/extraction-sandbox.test.ts`: the 5.3 KB adoption page at production limits fails as terminal `too_complex` before the deadline while a 20 ms timer keeps firing (longest gap asserted under 1 s); 19,900 empty paragraphs with a 1 s test deadline fail as terminal `extract_timeout` within 3 s; Readability's limit reached for real through parser-built elements (2,113 tags, about 23,000 elements) is terminal `too_many_elements`; a missing worker script is a retryable `ExtractWorkerError` with code `ERR_MODULE_NOT_FOUND` and no path in its message; a normal article and a barrier page through the worker; an import stopped at the deadline is recorded as a bookmark with the new message, logged as `extract_timeout` at stage `extract` without the URL, and never retried; a 200,000-newline brief fails as `too_complex` and an ordinary brief still publishes. The Readability-throws test in `import-robustness.test.ts` now calls `parseArticle` in-thread, because a patched prototype on the main thread can't reach the worker.
- **Not verified.** Linux and the production container: RSS there, the worker's real start-up time on Northflank's CPU share, and whether 192 MB fits alongside the live process under load. Real sites: how many real articles exceed 192 MB (none of the synthetic pages resembling real articles did). Whether an out-of-memory worker is always reported as `ERR_WORKER_OUT_OF_MEMORY` rather than ending the whole process (it was in every run here). `npm run dev` (tsx watch) was not run; the tsx CLI was.
- **Deploy needs.** None beyond the usual: no environment variables, no schema change, same Dockerfile and start command; older clients unaffected (stored HTML is unchanged). After a deploy, watch the `Import failed` lines for `too_complex`, `extract_timeout` and `ExtractWorkerError`, and the container's memory graph during imports.
- **Independent review of `4029295` (Opus 5.5): REQUEST CHANGES.** Fixed in a follow-up commit on the same branch, still not deployed:
  - **A worker's out-of-memory could end the whole process (blocking).** The reviewer's page: `<article><p>`, nine distinct `<b title>` of 8,000 characters, `</p>`, a 330-character paragraph and 1,900 `<p>word word word</p>` (110 KB, 1,914 tags). The parser re-opens the nine `<b>` with their titles in every paragraph (about 137 M characters of attribute text), and serialising that ended the whole Node process with "FATAL ERROR: Reached heap limit" (exit 134, native stack in the worker thread), reproduced locally on `4029295`. **Correction to the entry above:** an out-of-memory in a worker thread is not always reported as `ERR_WORKER_OUT_OF_MEMORY`; V8 can abort the whole process instead, so worker threads can't give the guarantee.
  - **Now a child process.** `extract-sandbox.ts` forks `extract-child.ts` (`dist/extract-child.js` in production) per extraction with `--max-old-space-size=192`, and talks to it over IPC (JSON). The child says it is ready once its modules have loaded, gets one request, sends one reply and exits.
    - Outcomes: the deadline still kills it (SIGKILL) as terminal `extract_timeout`. Any abnormal exit after it was ready (V8's heap abort, SIGABRT here; any signal or non-zero code without a reply) is terminal `too_complex`. A child that never became ready (missing file, failed start) is a retryable `ExtractProcessError` (`EXTRACT_CHILD_START`). A `RangeError` from the page (invalid string length, call-stack exhaustion) is terminal `too_complex` instead of a retryable internal error.
    - What the child gets: an environment of only `NODE_ENV` and `TMPDIR` (for tsx's cache), so no database, storage, provider or OAuth secrets. It inherits only module-loader flags from the parent (`--import`, `--require`, `--loader`, `--conditions`): how it gets tsx under the tests, tsx's CLI and `npm run dev`. Never `-e` or `--input-type`. stdout and stderr are ignored, so nothing the page causes reaches the logs.
    - Bounds: the child replaces a reply over 16 M JSON characters with `too_complex`.
    - Killing: the child is always killed on settle and on deadline. Children still running are SIGKILLed when the parent exits. The child exits when its IPC channel closes. An optional `signal` kills it early as a retryable `EXTRACT_ABORTED`; it is not wired to shutdown or lease loss, because shutdown already ends in `process.exit`, which kills the child.
    - Tested: no child processes and no zombies were left after the suite. After the parent called `process.exit` the child was gone at once. After the parent was SIGKILLed the child was still running 0.3 s later and gone within 8 s: an orphan lives until its current synchronous step yields or finishes.
  - **Amplification is stopped before serialising.** Right after parsing, one walk over elements, text and comments estimates the serialised size (tags, attribute names and values, text) and rejects the page as `too_complex` above 8 M characters (`PARSED_SIZE_LIMIT`). A page is at most 3 MB, and a parse can exceed its source only by implied end tags unless the parser amplified it, so 8 M is well above any real page. The reviewer's page now fails as `too_complex` in 0.4–0.65 s, the whole process tree peaking at 304 MB, and the parent stays alive (tested, at production limits). Below that check, a 400-character-title variant with a 48 MB test heap makes V8 abort the child (SIGABRT), which is reported as `too_complex` with the parent alive (tested).
  - **Where 192 MB cuts off.** **Correction to the entry above:** synthetic one-paragraph-per-element pages understated realistic cost. On encyclopedia-style pages (infobox, linked paragraphs with citations, reference list, navigation box), measured in the child at 192 MB: 9,652 elements passed 2 of 2, 12,152 2 of 2 and 12,816 3 of 3; 13,484 failed 3 of 3, 14,652 2 of 2 and 16,316 2 of 2. This matches the reviewer's finding: 12.6k passed 4 of 4, 15.7k failed. `ELEMENT_LIMIT` is therefore lowered from 20,000 to 12,000, so such pages are refused cheaply on the main thread as `too_many_elements`, with the message "This page has too many elements to process (more than 12,000)." instead of "Source HTML exceeds the element limit."
  - **Heap re-measured for a child process.** The child's RSS includes a whole Node process, so it costs more than a worker did. Peak RSS of parent (about 134–139 MB in the measuring script) plus child, at the cut-off:
    - 192 MB heap: 395–417 MB.
    - 224 MB: 423–435 MB (14,652 elements passed, 17,984 failed).
    - 256 MB: 454–478 MB.
    With the reviewer's 147 MB parent that is about 430, 450 and 490 MB in a 512 MB container. 192 MB is kept, because image transcoding and requests add to the parent; sharp runs only after the child has exited. An ordinary 36 KB article peaked at 249 MB for the pair.
  - **Hostile pages again (production limits, compiled build).** The 5.3 KB adoption page fails as `too_complex` in 2.4 s and the 17.9 KB one in 7.0 s, with the pair peaking at 394–395 MB and the parent's longest timer gap 12–16 ms. The parent's own RSS no longer grows at all.
  - **Added latency, re-measured.** A 41 KB article, median of 15 warm runs from the compiled build, load average about 4.5: 39 ms in-thread, 282 ms through the child, so about 245 ms more per import. The earlier 474 ms worker figure was measured under a load average near 280 and is not comparable.
  - **Test assertions loosened for CI load.** The deadline test allows 5 s overall, and the tick-count ratio is dropped (the longest timer gap must still be under 1 s). The deadline page is now 11,900 empty paragraphs plus a short paragraph, under the new element limit.
  - **Checks (tested, locally).** `npm run check`. `npm test`: 76 tests, 76 pass, 0 fail, in about 14 s. `npm run build`. `npm audit --omit=dev --audit-level=high`: 0 vulnerabilities. Output is still byte-identical on the three fixture pages.
    New tests: the reviewer's page at production limits; a child heap abort; the abort signal; `RangeError` mapping; flags passed to the child; and that no child is left running after each failure.
    Compiled path: `dist/extract-child.js` ran all the measurements from plain `node`, `extract` ran via `node --input-type=module -e` and `npx tsx`, and `node dist/main.js` started locally with `/health` 200. With the local PGlite database the server idled near 545 MB RSS in this session, the same for a build of `e0ae7f4`, so that figure says nothing about this change (production uses `pg`).
  - **Still not verified.** Linux RSS and Northflank's CPU share (child start-up there), real sites, `npm run dev`, a Docker build. Whether a SIGKILLed parent's orphan can run long: it exits at its next yield or when its step finishes.
  - **Deploy needs.** Unchanged: no environment variables, no schema change, same Dockerfile and `node dist/main.js` (the child file ships in `dist`). Watch `Import failed` lines for `too_complex`, `extract_timeout`, `too_many_elements` and `ExtractProcessError` (which replaces `ExtractWorkerError`).

- **Second review follow-up (13 November 2026).** Independent delta review of `7473169` (Opus 5.5): APPROVE; the parent process survived every probe. One non-blocking finding is fixed here: a child that never reports ready by the deadline is now a retryable start failure (`EXTRACT_CHILD_START`), not a terminal `extract_timeout`, so a slow host can't permanently fail an innocent page (test added with a child that hangs before ready). Deadline tests now use 3 s deadlines so child start-up fits. `npm test`: 77 pass, three runs in a row. Still open from that review: a signal from outside (for example the container's memory killer) after ready is reported as `too_complex`; the `signal` option is not wired to shutdown or lease loss.

### Release 0.6.1 (build floor 16) (13 November 2026)

- **Version.** `MARKETING_VERSION, BUILD` is `0.6.1`, `16`; the project was regenerated with `/usr/bin/python3 scripts/generate-project.py`. Authorized by the owner on 13 November 2026, together with the backend deploy.
- **What the app build carries** (all merged on 13 November 2026, entries above): one-tap saving in the share extension (#76), and the app fixes (#77): prefix search with scopes, storage-full handling with automatic removal of archived and finished downloads, the Save sheet, Share / Copy Link / Open Original, and reader progress.
- **Backend, separate from this build.** Import robustness (#75) and extraction in a bounded child process (#78) are merged but **not deployed** when this entry was written; the deploy is recorded separately once it happens. The app build does not depend on it.
- **Xcode Cloud.** Next Build Number should be 16 after build 15 (0.6.0); `ci_post_clone.sh` refuses the archive if it is lower. The result of the `v0.6.1` tag build is recorded after it finishes.
- **Not verified before release.** Everything visual and interactive in #76 and #77 (no simulator UI was driven), real Safari/Chrome sharing, VoiceOver, and automatic download removal against a really full limit. The TestFlight build on the owner's iPhone is the first such check.

### Backend dependency updates for `npm audit` (3 December 2026)

- **Why.** CI's `npm audit --omit=dev --audit-level=high` step began failing on `main` (seen on PR 81, which changes no backend code): advisories published after 13 November 2026 for `ws` (high), `cross-spawn` (critical, Windows-only command injection), `hono` and `@hono/node-server` (moderate). All four are transitive dependencies.
- **Change.** `npm audit fix` in `backend/`: lockfile only. `@hono/node-server` 2.1.3 → 2.1.11, `cross-spawn` 7.0.6 → 7.1.2, `hono` 4.13.13 → 4.13.23, `ws` 8.22.0 → 8.23.1. `package.json` is unchanged.
- **Tested locally (Node 22).** `npm audit --omit=dev --audit-level=high`: 0 vulnerabilities. `npm run check` passes, `npm test`: 77 pass, 0 fail, `npm run build` passes.
- **Not deployed.** Production still runs the backend deployed before 13 November 2026; the 13 November backend changes and this update are all undeployed.

### Interactive widgets, Up Next widget and Control Center controls (3 December 2026)

- **What changed (branch `feat/widget-controls`, not merged or released).**
  - The Continue Reading widget gets two buttons (iOS 17 `Button(intent:)`). **Done** runs `FinishArticleIntent`, a `LiveActivityIntent`, because WidgetKit documents that it runs a widget button's `LiveActivityIntent` in the app's process without opening the app (the library store and sync live in the app; the widget extension has neither). On iOS 27 it also declares `allowedExecutionTargets = [.main]`. In the app it takes the reader's Done Reading path (`AppState.finishReading`: local store, persisted Undo, donation, closes the reader if it shows the article) and awaits the sync that starts; offline, the edit stays queued and the next sync sends it, as for the in-app action. If saving fails the widget keeps showing the unread article; on iOS 26 and later the intent also asks to continue in the foreground (`continueInForeground(alwaysConfirm: false)`, with `supportedModes = [.background, .foreground(.dynamic)]`). On iOS 17 to 25 a background intent can't open the app, so there it only leaves the widget unchanged. **Next** runs `ShowNextArticleIntent`, which only moves a cursor in the App Group, so it runs in the widget extension and never changes the library.
  - With nothing in progress the widget shows the top Up Next article (`LibraryQueries.upNext`); with an empty Library, "Save something to read", which opens the Save sheet (`offlinereader://save`). Signed out, it says "Sign in to PageStash". The stale "Updated …" line is removed.
  - New Up Next widget (medium: 2 rows, large: 4): title, site and reading time; each row deep-links to its article. New families on Continue Reading: `accessoryCircular` (progress gauge of the article in progress) and `accessoryInline` ("3 to read · 12 min left": unfinished Library articles, then the time left in the article in progress once downloaded). Small widgets use headline-sized text for StandBy and CarPlay. `systemExtraLargePortrait` is not adopted (iOS 27 only, and the app is iPhone-only).
  - Two iOS 18 controls (`ControlWidgetButton`, inside `if #available(iOS 18.0, *)` in the widget bundle): **Continue Reading** opens the article in progress, else the top of Up Next, else the Library. **Save Link from Clipboard** opens the app, waits until it is active, checks for a probable web link with `detectedPatterns(for:)` (no prompt), and only then reads the clipboard; iOS shows its "PageStash would like to paste from …" alert (Allow Paste / Don't Allow) unless Paste from Other Apps is set to Allow. A link goes through the Save sheet's path (`SharedLink.validate`, `AppState.save`) and the Library status line says it was saved; no link, Don't Allow, or a failed save opens the Save sheet (pre-filled with the link and the error after a failure).
  - The snapshot (`ReadingWidget.Snapshot` in ReaderCore, same App Group key, decodes snapshots from earlier builds) now carries up to 10 Up Next articles, the count to read, minutes and sign-in state. The app writes it and reloads both widget kinds only when its content changes, on every library reload and now also when the app goes to the background (so an article left open in the reader reaches the widget). WidgetKit reloads after each button's intent; Done's reload sees the snapshot the app wrote before `perform()` returned.
  - The widget extension now links ReaderCore (`scripts/generate-project.py`: framework phase and package dependency); no Info.plist, entitlement, capability or bundle identifier changed. No intent is discoverable in Shortcuts and none is a tool intent. A future Listen control has a marked place in the widget bundle.
- **Tested.** `swift test` in `ios/ReaderCore` (new `ReadingWidgetTests`: selection, Next cursor and wrap, cursor reset when the lead changes, empty/signed-out/not-set-up states, inline text, list length, minutes, legacy decoding). App tests updated for the snapshot store and the save deep link. Unsigned device and simulator builds with Xcode 27.2, the headless test run on the iOS 27.2 simulator and `ci_post_clone.sh` (results in the PR). The built App Intents metadata lists the four widget intents in both the app and the widget extension, non-discoverable, with Done marked `SessionStarting` (Live Activity) and `ForegroundContinuable`. The first simulator test run caught a launch crash in this change (the snapshot code read `AppState.shared` while `AppState.reload` ran inside its initializer); `SystemIntegration.update` now takes the store and word counts.
- **Review (3 December 2026).** Independent review of `c5c7d59` (PR 82): REQUEST CHANGES. Fixed in the follow-up commit:
  - Blocking: Next's cursor could keep the widget on an Up Next article after the owner went back to the article in progress, because it was dropped only when the lead changed. Now opening any article in the app clears it (`SystemIntegration.didOpen`, which also reloads the widgets), and the cursor records the lead's progress, so reading the lead further also ends it. Tests: same lead read further (ReaderCore) and opening an article clears the cursor (app test).
  - `offlinereader://save` while signed out no longer leaves a Save sheet request that pops up after signing in.
  - The finish button says **Archive** (accessibility: "Archive without reading") for an article with no progress, and **Done** otherwise; the action is the same Done Reading. The choice is `ReadingWidget.Display.finish`, tested.
- **Not verified.** Nothing was rendered: every widget size, the Lock Screen families, StandBy, CarPlay and both controls are unchecked visually. On a device: that Done really runs in the app's process in the background on iOS 17 to 27 (documented, not observed), that the app need not have Live Activities for that, that `continueInForeground` from a widget opens the app on iOS 26+, what the paste alert looks like when the control opens the app, and that controls work from the Action button. Xcode 16.4 compilation (CI is the first check).

### Structured Reading Context notes, topics and Library row lines (3 December 2026)

- **Request (reported).** Generate the on-device note with Apple's guided generation instead of parsing free text. Add two to four topic tags per article, searchable and filterable in the Library and removable per article. Add an optional one-line "why read this" under Library rows, with a Settings switch.
- **Change.**
  - `LocalLanguageModel` gained `respondNote`/`streamNote` (`NoteRequest` in, `NoteDraft` out). The Apple providers implement them with the `@Generable` structs `GuidedNote` and `GuidedRelatedNote` in `AppleModel.swift`, streamed through `streamResponse(to:generating:options:)` with partial snapshots. Private Cloud Compute does the same with `ContextOptions(includeSchemaInPrompt: true, reasoningLevel: .light)`. The sectioned-text prompt and parser are gone. There's no text fallback, because the framework reports guided generation for every model PageStash uses (measured below). Long articles' part notes are still plain text.
  - The chunk-then-combine plan, the private-cloud route and fallback, cancellation, one job at a time and the quiet and foreground rules are unchanged. Only the final combining call streams, and only when the caller passes a `partial` handler. `LocalAI` does, because its jobs run only in the foreground. The plain `respondNote` path is there for later background work.
  - The budget now pays for the schema: instructions 360 → 800 estimated tokens and the answer cap 520 → 753 (see the review fixes below). A tag list gets up to 120. On a 4,096-token window without token counts, an article goes in whole up to 1,259 estimated tokens (it was about 1,740), with up to 22 history entries (it was 28).
  - Topics are a field on the main note, not a separate `contentTagging` call (reasons in ARCHITECTURE). The prompt lists the library's existing tags, most used first. The suggestions are lower-cased and capped at four, and an existing tag's spelling is reused when one matches. They're stored with the note as optional `topics` and `removedTopics` (device only, no server or sync change), and the gist as optional `gist`. Older notes and server notes still decode.
  - The sheet fills in as the note streams. It shows topics as chips; tapping one offers Remove, and a regenerated note keeps the removal.
  - Library search also matches topics. The filter menu gains a **Topics** submenu with counts, and the button now shows whenever there are collections or topics.
  - Library rows show one line from the note (its gist, or an older note's first summary sentence). The line is truncated to one line, hidden at accessibility sizes and behind **Settings → Reading Context → One-Line Summaries in Library** (on by default). The Private Cloud switch moved under its own **Apple's Private Cloud** heading.
  - No Info.plist, entitlement, signing, server or project-generator change. No new source file in the app target; `Topics.swift` is in ReaderCore.
- **Checks (tested, Xcode 27.2 on macOS 27.2.1).**
  - ReaderCore `swift test`: 118 tests pass (108 before plus new ones). The new tests cover note resolution, streamed partial notes against the plain path, the clipped tag vocabulary, an empty summary, topic tidying and reuse, counts, search and removal across regeneration, row lines, and older notes and digests through the store.
  - The unsigned device and simulator `xcodebuild` builds succeed. So does `ci_post_clone.sh` (the project matches the generator). Headless `xcodebuild test` on the iPhone 17 / iOS 27.2 simulator: 35 tests passed, 0 failed.
- **Measured on this Mac.**
  - `SystemLanguageModel.default.availability` is still `unavailable(modelNotReady)`, `contextSize` reads 0, and so does the `contentTagging` model. A guided `respond(generating: GuidedNote.self)` from a command-line probe threw "The model is not available."
  - `capabilities.contains(.guidedGeneration)` is true for the default model, the content-tagging model and `PrivateCloudComputeLanguageModel` (an unentitled probe).
  - JSON-encoded schema sizes: `GuidedNote` 661 characters, `GuidedRelatedNote` 1,610.
- **Not verified.**
  - Anything against the real model: whether guided generation fits the window with these budgets, latency, output quality, tag quality and consistency, gist quality, guardrails and streaming behaviour.
  - How the framework renders the schema in the prompt, and so its real token cost.
  - The sheet, chips, filter menu and row line on a simulator or device. No UI was driven; this needs a phone with Apple Intelligence ready.
  - Builds with Xcode 16.4 or 26.x. CI is the first check of the gating.

- **CI on PR 81 (`2016fd8`): failed.** Xcode 16.4 / Swift 6.1 couldn't type-check `LibraryList.body` in time (`Views.swift:372`).
  - **Measured locally** with Xcode 27.2 and `-warn-long-function-bodies=300 -warn-long-expression-type-checking=200`: `LibraryList.body` took 450 ms. Two pre-existing bodies I didn't touch were also over the limit: `ReaderScreen.body` 461 ms and `ShareSaveView.body` 344 ms. No single expression went over 200 ms.
  - **Fix.** `LibraryList.body` is split into small functions: rows, list styling, search and filters, status bar and alerts. The filter menu is now its own view (`LibraryFilterMenu`) with explicit closure types. `visibleItems` uses early returns. `ArticleRow` gets a `rowLine` property. The sheet's list content is split into `content`, `note`, `generateSection` and `topicsSection`. Behaviour is unchanged.
- **Independent review of `2016fd8` (Opus 5.5): REQUEST CHANGES.** Fixed in the follow-up commit:
  - **B1, blocking.** The answer cap (700) was smaller than the longest note the schema allowed (about 830–900), so a full note could be cut off mid-answer and lost. The cap is now derived from the schema (`NoteSchema.maxAnswerTokens`: 753 with relations). Relations are capped at 3 per list and New Here at 4 so the plan still fits; the totals are 3,841 of 4,096. Because the schema's real token cost is unknown, a streamed note that fails as cut off or malformed keeps its last partial snapshot when that has a summary. `decodingFailure` (iOS 26) and `GeneratedContent.ParsingError` (iOS 27) both map to the new `malformedAnswer`. Tests cover a fake stream that yields a partial note and then fails, and the cap against the schema and window.
  - **N1.** Quiet jobs no longer stream, so the app also uses the plain `respondNote` path.
  - **N2.** A saved note or a removed topic updates one entry in `AppState.notes` instead of rereading every note.
  - **N3.** Server notes, from refresh and from generation, update their entry too.
  - **N4.** ARCHITECTURE now gives the error mapping for both systems.
  - The `ParsingError` mapping is type-checked only. It can't be unit-tested without the framework.
- **Follow-up checks (tested, Xcode 27.2).**
  - `swift test`: 120 passed.
  - Unsigned device and simulator builds: succeeded.
  - Headless simulator `xcodebuild test`: 35 passed, 0 failed.
  - `ci_post_clone.sh`: passed.
  - Rebuilt with both type-check thresholds at 100 ms: nothing in a file this PR touches is flagged. The pre-existing `ReaderScreen.body` (138 ms) and `ShareSaveView.body` (150 ms) remain. Whether Xcode 16.4 now compiles is for CI to show.

### Listen: articles read aloud (3 December 2026, branch `feat/listen`, not merged)

- **What changed.** A Listen button in the reader's bottom bar (beside Aa) reads the downloaded article aloud, offline, with installed system voices, from the first line on screen. Compact controls (previous/next sentence, play/pause, speed 0.8×–2×, voice, stop) show above the bottom bar while it plays and hide with the bars. The reader highlights the spoken sentence (CSS Custom Highlight API, iOS 17.2+) and scrolls to keep it in view, except for 4 s after the reader drags. Playback continues when the reader closes, in the background and (by design) with the iPhone locked; the Library shows a Now Listening row. Now Playing uses the NowPlaying framework on iOS 27 with the iOS 27 SDK, else MediaPlayer, never both. At the end it stops and records the position as 1, like scrolling to the end; nothing is archived. New `Listen to Article` intent (an `AudioPlaybackIntent`, requires an unlocked iPhone) and a seventh App Shortcut. Signing out stops playback. Design in [ARCHITECTURE.md](ARCHITECTURE.md#listening-3-december-2026-branch-featlisten-not-released).
- **Engine choice.** Buffers from `AVSpeechSynthesizer.write` played through `AVAudioEngine` under a `.playback`/`.spokenAudio` session, not `speak()`, because of an unanswered forum report that `speak()` stalls on lock. Whether `write` keeps synthesising ahead while locked is a hypothesis until tried on a device.
- **Info.plist.** `UIBackgroundModes` gains `audio` in `Info.plist` and `Info-Debug.plist` (authorized in the brief). No other key, capability or entitlement. Personal Voice is excluded (no authorization request). The project was regenerated with `/usr/bin/python3 scripts/generate-project.py` for the two new app files.
- **Tested (locally, Xcode 27.2).** `swift test` in `ios/ReaderCore`: 122 tests, 0 failures, including 13 new `ListeningTests` (sentence splitting and offsets, spacing-independent keys, long-sentence cuts, position↔sentence round trips, the restart-at-end rule, `<html lang>`, clock estimate and calibration, time→sentence, 15 s skip arithmetic, voice ranking and saved choice, speed labels). Unsigned `xcodebuild` builds for generic iOS device and for the simulator: both succeeded. The simulator build also succeeded with the NowPlaying gate temporarily forced off (`compiler(>=99)`), so the MediaPlayer-only path compiles. Headless `xcodebuild test` on an iOS 27.2 simulator: 35 of 35 passed on the final source (iPhone 18 Pro). One earlier run on another simulator, while a second builder's tests ran concurrently, failed `SettingsThemeTests.testThemeChangesInPresentedSettingsWithoutRecreation` (editing focus), which this change does not touch; it passed in the run before and the run after. `ci_post_clone.sh`: project matches the generator.
- **Not verified.** Anything audible: no speech was played (the simulator UI was not driven). Playback with the screen locked, Lock Screen / Control Center controls, CarPlay Now Playing, interruptions (a call), unplugging headphones, the iOS 27 `MediaSession` becoming primary (a forum report says it fails on the simulator), the highlight and scroll following on real articles, how far the sentence-position fallback (reader closed) drifts from the scroll position on image-heavy articles, VoiceOver and the largest Dynamic Type sizes in the bottom bar and controls, the Settings path named in the voice picker (taken from iOS 17/18), and Siri running Listen to Article. Xcode 16.4 (CI) was not available; the MediaPlayer path was compiled here with the NowPlaying gate forced off.
- **Owner checks on the iPhone.** (1) Open a long downloaded article, scroll partway, tap the headphones: speech should start at the first line on screen, with the sentence highlighted and the page following. (2) Lock the iPhone and wait at least two minutes: speech must continue. (3) On the Lock Screen and in Control Center: title and site, play/pause, ±15 s, scrubbing; repeat in CarPlay if available. (4) Call the iPhone or start a Siri request mid-sentence: it pauses, and resumes after the call if iOS allows. (5) Disconnect headphones: it pauses. (6) Close the reader: speech continues and the Library shows Now Listening; tap it to return. (7) Change speed and voice in the controls; with only standard voices installed the voice picker should point to Settings. (8) Let a short article finish: listening stops, the article shows as read to the end, and it stays in the Library. (9) Ask Siri "Listen in PageStash".
- **Review follow-up (3 December 2026).** Independent review of PR 84 at `c55ed3d` (the first commit plus a merge of `origin/main`): REQUEST CHANGES. Fixed in the follow-up commit:
  - **B1, stale cue (blocking).** Stopping or finishing never cleared the spoken-sentence cue, so the highlight stayed and every later reader restore scrolled back to where listening stopped (or to the bottom after a finished listen), and saved that older position. Now stopping, finishing and signing out clear the cue and the highlight, the reader acts only on a live listen of its own page (`ListeningFollow.action` in ReaderCore, tested), and the end-of-article scroll is gone (finishing still records progress 1).
  - **N1, elapsed time ran ahead after a seek.** The player node started before any audio was scheduled, so its clock ran through silence. It now starts only once a sentence is scheduled, and each sentence's start is the node's sample time when its audio begins (also after synthesis lagged); `ListeningClock.elapsed` keeps the playhead within the sentence (tested).
  - **N2, dead engine after a media-services reset.** The engine, player node and time-pitch unit are rebuilt (and the connected format forgotten) on a reset. A failed `engine.start()` now pauses and shows "Listening Paused" with the reason instead of showing playback with no sound.
  - **N3, type-check margin.** The reader's bottom overlay is its own view (`ReaderBottomOverlay`) and its toolbar a `@ToolbarContentBuilder` function. Measured with `-warn-long-function-bodies`/`-warn-long-expression-type-checking` on Xcode 27.2: `ReaderScreen.body` 111 ms before, 63 ms after; `readerToolbar` 26 ms.
  - **Locked-playback hardening.** Pausing, an interruption and an engine configuration change now discard synthesis and scheduled audio (a new generation), and playing again restarts the current sentence, so completions fired by a stopping engine can't skip sentences or finish the article while paused; completions that arrive while not playing are ignored. The end of each utterance comes from the empty buffer or from the synthesizer delegate's `didFinish`, whichever is first (`didCancel` discards), so synthesis can't stay waiting. A visible consequence: resuming starts the paused sentence again from its beginning.
  - **Checks after the fixes (tested, locally, one build at a time).** `swift test`: 124 tests, 0 failures (15 `ListeningTests`, 2 new). Unsigned device and simulator `xcodebuild` builds succeeded, and the simulator build also with the NowPlaying gate forced off. Headless `xcodebuild test` on an iOS 27.2 simulator (iPhone 18 Pro): 35 of 35 passed. `ci_post_clone.sh`: project matches the generator. Still not verified: everything audible and on a device, as listed above; the delegate's `didFinish` firing for `write` is reported, not tested here.
- **Second review's follow-ups (3 December 2026, branch `feat/intents-upgrade`).** Three non-blocking findings from the independent review of the Listen feature, fixed: (a) a paused listen no longer pulls the reader back on reopen. `ListeningFollow.action` now takes `playing`; while paused it highlights the sentence without scrolling, so the restored position (and the position saved from it) is the reader's own (tested in ReaderCore). (b) A sentence's playback completion is ignored unless the engine is running, so completions fired by a system engine stop that arrive before its interruption or configuration-change notification can't advance a sentence or finish the article. (c) If the synthesizer cancels an utterance the app didn't cancel (`didCancel` for the current generation while playing), the sentence is synthesised again instead of leaving synthesis waiting with nothing scheduled. (b) and (c) are type-checked and built only; neither path can be triggered without real audio interruptions on a device.

### Shortcuts actions, Find Articles filters, export and Undo (3 December 2026, branch `feat/intents-upgrade`, not merged)

- **What changed.** New file `ArticleActionsIntents.swift`: Get Article Text, Get Unread Articles (order, collection, topic, maximum minutes, maximum count), Archive Article, Move to Library and Add Article to Collection, all requiring an unlocked iPhone and using the Library's own store-then-sync paths. `ArticleEntity` gains reading time, percent read, Archived, collections, topics and date saved as `@Property` values; `ArticleQuery` adopts `EntityPropertyQuery` for Shortcuts' Find Articles filters and sorting; `ArticleEntity` is `Transferable` (plain text, then link). Mark Done Reading and Archive Article adopt `UndoableIntent` (iOS 26 SDK gate); `ArticleEntity` adopts `SyncableEntity` (iOS 27 SDK gate, pass-through: the ID is the server UUID). Filter, sort, saved-date and export-text logic is `ArticleFilters` in ReaderCore. Not adopted, with reasons in ARCHITECTURE: `CancellableIntent`, `IndexedEntityQuery`, `LongRunningIntent`, rich-text/Markdown export, AppIntentsTesting. No tool intent, no new App Shortcut (still 7), no Info.plist, entitlement, signing or server change; the project was regenerated with `/usr/bin/python3 scripts/generate-project.py` for the new app source file.
- **Tested (locally, Xcode 27.2, one build at a time).** `swift test` in `ios/ReaderCore`: 156 tests, 0 failures (148 before; 8 new `ArticleFiltersTests`). Unsigned `xcodebuild` builds for generic iOS device and for the simulator: both succeeded with no warnings in the touched files. Headless `xcodebuild test` on the iPhone 17e / iOS 27.2 simulator: 39 passed, 0 failed (2 new: the entity's new properties, and the export of an article no longer on the iPhone). `ci_post_clone.sh`: project matches the generator. The built `Metadata.appintents` lists the five new discoverable intents with authentication required, `Undoable` on Mark Done Reading and Archive Article, `ArticleEntity` with the `Syncable` and `Indexed` protocols, exportable types `public.utf8-plain-text` then `public.url`, the six new properties, and `ArticleQuery` with seven filterable properties and three sort options; 7 App Shortcuts.
- **Not verified.** Anything in Shortcuts or Siri on a device: the Find Articles filter UI, the collection and topic pickers, what other apps receive from an article, whether Shortcuts or Siri actually offers Undo for the two intents, and cross-device resolution through `SyncableEntity`. `perform()` of the new intents is not unit tested (only their ReaderCore logic and the entity). Xcode 16.4 compilation is for CI; the iOS 26 and 27 gates were not compiled with older Xcodes here.
- **Owner checks on the iPhone.** (1) In Shortcuts, build "Get Unread Articles" (Shortest First, Maximum Minutes 10, Topic: pick one) → "Show Result": it should list only short downloaded unread articles with that topic. (2) "Find Articles where Reading Time is less than or equal to 10 and Collections contains <a collection>", sorted by Date Saved: check the results against the Library. (3) "Get Unread Articles" (Maximum Count 1) → "Create Note" (or "Add to Note"): the note should contain the title, site, link, the AI-labelled Reading Context summary if one is saved and the article text; a "Get Contents of URL" or "Open URLs" step after it should receive the link. (4) Run "Mark Done Reading" and "Archive Article" from a shortcut on iOS 27 and look for Undo (shake, or the Undo offered in the result); undo should put the article back in the Library, with its position after Done Reading. Also "Add Article to Collection" with a new name, then check the Library row.

### Notes while charging and Prepare for Offline (3 December 2026)

- **Request (reported).** Write Reading Context notes while the iPhone charges (a `BGProcessingTaskRequest`), and add a user-started Prepare for Offline that downloads unread articles and writes their notes, continuing in the background on iOS 26 (`BGContinuedProcessingTaskRequest`) with progress and Cancel. Show diagnostics and a switch in Settings.
- **Change.**
  - ReaderCore `NoteBackfill`: which article is next (newest downloaded, unfinished, unarchived article without a note), how a model error affects a run, when to reschedule, the run loop, and Prepare for Offline's targets and "N of M" tally.
  - App `BackgroundNotes.swift`: registering, scheduling and running the charging task (`com.akhilvuputuri.offlinereader.notes`), Prepare for Offline (`com.akhilvuputuri.offlinereader.prepare.*` on iOS 26, foreground-only otherwise), and completing each task exactly once. `BackgroundNotesViews.swift`: the Settings sections **Notes While Charging** (switch **Write Notes While Charging**, on by default, and the last run) and **Prepare for Offline**, and the Library menu item.
  - `LocalAI`: `unattendedGate` and `writeUnattended` run notes as its one job (plain `respondNote` requests, never Private Cloud Compute, never replacing a note; cancelling the run cancels the job). Unattended jobs survive leaving the foreground; foreground quiet jobs still stop. Quiet work no longer records rate limiting, a busy model or an unavailable model as the article's failure.
  - `LocalModelError.rateLimited` is new and `AppleModel.swift` maps both systems' `rateLimited` to it (two lines; `concurrentRequests` stays `busy`). `NoteBackfill` stops for now on either.
  - `BackgroundDiagnostics` records the latest charging run (start, finish, notes written, failures, stop reason, whether scheduled; an interrupted run shows as incomplete after relaunch) and whether a notes request is pending. `Downloads.transferringItemIDs()` lists articles still transferring.
  - `AppState`: two lines (register the charging task at launch; schedule it when the app goes to the background). `Views.swift`: three lines (menu item and two Settings sections).
  - **Info.plist and Info-Debug.plist (authorized):** `UIBackgroundModes` gains `processing`; `BGTaskSchedulerPermittedIdentifiers` gains `com.akhilvuputuri.offlinereader.notes` and `com.akhilvuputuri.offlinereader.prepare.*`. No entitlement (no GPU resource), signing or capability change. The project was regenerated for the two new app files.
- **Checks (tested, Xcode 27.2 on macOS 27.2.1).**
  - ReaderCore `swift test`: 141 tests pass, including 9 new `NoteBackfillTests`: selection and order, error dispositions, rescheduling, a rate-limited run that stops without blaming the article and a second run that resumes without rewriting (through `LocalReadingContext.write` with the fake model: no streamed notes, four plain note requests), a failed article skipped and a busy model waited for, gate stops, prompt cancellation, Prepare waiting for downloads after notes stop, and targets and tally.
  - Unsigned device and simulator `xcodebuild` builds succeed; also a simulator build with the `compiler(>=6.2)` gates in the two new files forced off (the path Xcode 16.4 compiles). Headless `xcodebuild test` on the iPhone 17 / iOS 27.2 simulator: 38 passed, 0 failed (one new diagnostics test). `ci_post_clone.sh`: the project matches the generator.
- **Not verified.**
  - Anything that needs iOS to run a background task: whether and when the charging task runs, expiry and unplugging, throttling of the model in the background, and the continued processing task's Live Activity, progress and Cancel. Simulating launches with `_simulateLaunchForTaskWithIdentifier:` needs a debugger attached to a device. No UI was driven.
  - Any note from the real model (this Mac reports `modelNotReady`); only the fake model wrote notes.
  - Whether registering a continued processing handler with the full unique identifier (rather than the `.*` pattern) is what iOS expects; the SDK header says such handlers may be registered after launch and that identifiers use the `prefix.*` form. Builds with Xcode 16.4 or 26.x: CI is the first check.
  - Failures the model reports for an article are remembered only until the app quits, so a declined article may be tried again on a later night.
- **Owner check after a night on the charger.** Keep Background App Refresh on, leave PageStash in the background (don't swipe it away) with a few downloaded articles without notes, and charge overnight. Then open **Settings → Notes While Charging**: "Last run" should show a time during the night, how many notes were written and why it stopped; those articles' Library rows should show a one-line summary. "Hasn't run yet" or "Waiting for iOS" means iOS didn't run it. For Prepare for Offline on iOS 26: start it from the Library menu, go Home and check the progress shown by iOS counts up and Cancel stops it.
- **CI on PR 85 at `7e698f1` (`f533b5a` plus a merge of `origin/main`; `UIBackgroundModes` merged as `audio`, `fetch`, `processing`): passed**, including the Xcode 16.4 compile.
- **Independent review of `7e698f1` (Opus 5.5): REQUEST CHANGES.** Fixed in the follow-up commit:
  - **B1, blocking.** Settings could say "Next run requested from iOS." after iOS had consumed the request. `notesBegan` now clears the remembered flag, and Settings reads whether iOS holds a charging request from `BGTaskScheduler.pendingTaskRequests()` every 5 seconds instead of from diagnostics.
  - **B2, blocking.** On iOS 26, Cancel did nothing between submitting the continued task and iOS starting its handler, and a handler that never came left Prepare stuck at "Starting…". The submitted identifier is kept; Cancel before the handler starts withdraws the request (`cancel(taskRequestWithIdentifier:)`) and finishes as "Cancelled before it started."; a handler for a withdrawn or old request completes at once. With the iOS 27 SDK on iOS 27 the request is submitted with the async `submitTaskRequest(_:)` (the synchronous `submit` is deprecated there "to capture all error conditions"), off the main thread as the header asks; if it throws, Prepare runs in the foreground and says so.
  - **N1.** The finished reason reads "Nothing more to write for now." (true also after failures or articles left for Private Cloud Compute).
  - **N2.** A foreground preparation records why it was cancelled: "Cancelled; downloads already started continue" for Cancel, "Stopped when PageStash left the screen…" for leaving the app.
  - **N3.** Low Power Mode now waits 30 minutes before the next charging request, like heat and throttling.
  - **N4.** Articles that quiet or unattended work left for Private Cloud Compute are remembered per content version (in the app's defaults, cleared on sign-out) and skipped by both the runs and the "is there work" check while the private cloud stays allowed, so a background visit no longer requests a run that would write nothing.
  - **N5.** The continued task's progress is counted in hundredths of an article and refreshed every second from the current unattended job's progress, which moves between the model calls of a long article. A short article is one call and still moves only when it finishes, and the opening sync shows no progress, so a slow first step could still look stalled to iOS (not measured).
- **Follow-up checks (tested, Xcode 27.2).** `swift test`: 156 passed (the merge of `origin/main` brought more tests). Unsigned device and simulator builds: succeeded, plus simulator builds with the `compiler(>=6.4)` gate, and with both the 6.2 and 6.4 gates, forced off in the new files. Headless simulator `xcodebuild test`: 38 passed, 0 failed (`ArticleWebViewTests/testLongHeaderScrollAndFontThemeRestoration` passed in the full run). `ci_post_clone.sh`: passed.

### Ask Your Library and Ask PageStash (3 December 2026)

- **Request (reported).** Ask a question across all saved articles and get a short answer that cites the articles it used, each tappable. On-device on iOS 26 and later; on iOS 27 also let the model search the app's Spotlight index with `SpotlightSearchTool`. An App Intent "Ask PageStash". No Private Cloud Compute.
- **Change.**
  - ReaderCore `LibraryQuestion.swift`: candidates from a new ranked FTS5 query (`LocalStore.rankedSearch`, any content word, BM25 with titles weighted 3×) plus note topics and gists; passages from up to four articles scored together (the BM25 scorer is now shared, `ArticleQuestion.scores`, behaviour unchanged), each article's best passage first, every passage under its numbered article; the prompt; follow-up turns (last three within 450 estimated tokens); citation checks (`resolve`). Budget on a 4,096-token window: (4096 − 300 answer − 450 overhead) × 0.6 = 2,007 estimated tokens of passages, 0.35 (1,171) on overflow.
  - `LocalLanguageModel.streamCitedAnswer` (`CitedAnswerRequest` → `CitedAnswerDraft`), with a default that streams plain text and so shows as uncited. The on-device provider uses the new `@Generable GuidedCitedAnswer { answer; sources: [Int] (≤ 4) }`. Its JSON schema measured 405 characters.
  - iOS 27 (`LibrarySpotlight.swift`, `compiler(>=6.4)` and `#available(iOS 27)`): only when local matching is weak, a tool session with `SpotlightSearchTool` (`.focused(.documents(…))`, `.compact`, CoreSpotlight source, at most 8 results) finds article IDs from `searchResults`, which go first into the same passages and citation checks. Throws or empty results fall back to the baseline. **The baseline is the default** on every system, because it alone builds the prompt and checked citations and the tool path costs a second model call that has never run. Spotlight index v4 adds `addedDate`; existing installs re-index once.
  - App: `LocalAI.askLibrary` (new file, uses `hold`/`release` so quiet note work pauses), the **Ask Your Library** sheet (Library **…** menu, shown when the device supports Apple Intelligence; bottom composer, streaming answer, Sources rows that open the article and show the passage used, follow-ups, unavailable/nothing-found/uncited states and the on-device privacy line), and **Ask PageStash** (`.requiresAuthentication`, dialog naming sources, snippet whose sources open the article, eighth App Shortcut; added to the sign-out donation clearing). No `@AppIntent(.tool)`.
  - No Info.plist, entitlement, signing, version or server change. The project was regenerated for four new app files.
- **Checks (tested, Xcode 27.2 on macOS 27.2.1).**
  - ReaderCore `swift test`: 151 passed (19 new). The scripted model covers candidate ranking, follow-up retrieval, weak-match detection, multi-article passage selection within budget, gist and opening fallbacks, the budget arithmetic, turn trimming, citation validation (out-of-range, repeated, invented and "don't say" answers), streaming to a complete cited answer, the overflow retry, nothing-found without a model call, the plain-text default and the ranked FTS query against a real store.
  - Unsigned device and simulator `xcodebuild` builds succeed (simulator also from a clean derived-data folder). Headless `xcodebuild test` on the iPhone 17e / iOS 27.2 simulator: 37 passed, 0 failed. `ci_post_clone.sh`: passed.
- **Measured on this Mac.** `SystemLanguageModel.default.availability` is still `unavailable(modelNotReady)`, so no real answer was generated.
- **Not verified.**
  - Anything against the real model: answer quality, whether it cites the right sources, the real token cost of the schema, latency, guardrails.
  - The Spotlight tool path: whether `.focused(.documents)` with these attributes returns our articles on device, whether all `searchResults` replies arrive before the 200 ms drain ends, and how much of the window the tool's output uses.
  - Ask PageStash from Siri with the app in the background (it streams; Apple advises against streaming in the background).
  - The sheet and snippet on a simulator or device (no UI was driven), and builds with Xcode 16.4 or 26.x (CI is the first check of the gating).
  - Opening a citation at its passage is not implemented: the reader opens the article at its own position.
- **CI on PR 86 (`2fb3054`, `b61374a` plus a merge of `origin/main`): passed**, including the Xcode 16.4 / Swift 6.1 compile.
- **Independent review of `2fb3054` (Opus 5.5): REQUEST CHANGES.** Fixed in the follow-up commit:
  - **B1, blocking.** A cut-off answer was thrown away: `malformedAnswer` (the cap reached, `decodingFailure` on iOS 26, `ParsingError` on iOS 27) replaced the streamed text with a failure. Cause: the 300-token cap fit 120 English words but not a non-English answer, and the source list, written last, is what a cut removes. The cap is now 500, from the schema's maximum (about 162 tokens for 120 English words, up to three times that in other languages, plus about 14 for the source list and keys). The passage budget becomes (4096 − 500 − 450) × 0.6 = 1,887 estimated tokens (1,101 on the retry, 1,617 with full history); the reviewer measured about 2,250 of 4,096 in use before, so the window still has room. An answer that still ends in `malformedAnswer` after text arrived is finished as it stands (uncited if its sources were cut), as `LocalReadingContext` keeps a partial note.
  - **N1.** `candidates` ranks every match and `answerable` keeps the first four with text or a gist, so title-only matches of articles not on the iPhone no longer crowd out answerable ones.
  - **N2.** The 200 ms drain is replaced: after the search session, the app counts this tool's calls in `session.transcript` and waits until that many query tokens have reported `.complete` (none: at once). A 5-second limit remains only as a backstop.
  - **N3.** The tool session has no answer cap (it could cut off the tool call) and sets `toolCallingMode = .required`. Each run logs (`os.Logger`, category `AskLibrary`, counts only) whether it errored, found nothing or found articles. Results already returned are used even if the model's reply fails.
  - **N4.** A follow-up's Spotlight search gets the question plus the previous question.
  - **N5.** Ask PageStash uses one non-streaming request (`respondCitedAnswer`, `respond(to:generating:)`) and yields once.
  - **N6.** Retrieval and `isWeak` run off the main actor together. ARCHITECTURE no longer claims the model runs one request at a time: `hold` pauses quiet note jobs only.
- **Follow-up checks (tested, Xcode 27.2).**
  - `swift test`: 170 passed (166 after the merge, plus 4 new: a partial answer then `malformedAnswer` is kept as uncited, `malformedAnswer` with no text still fails, the non-streaming path makes one request and yields once, `answerable` skips text-less candidates and stops at four).
  - Unsigned device and simulator builds: succeeded.
  - Headless `xcodebuild test` on the iPhone 17e / iOS 27.2 simulator: 37 passed, 0 failed. `ArticleWebViewTests/testLongHeaderScrollAndFontThemeRestoration`, which flaked for the reviewer, passed.
  - `ci_post_clone.sh`: passed.
  - Still not verified: whether `.required` makes exactly one tool call or keeps calling, whether every query reports `.complete`, and everything that needs the real model.

### Translate: on-device article translation (3 December 2026, branch `feat/translate`, not merged)

- **What changed.** On iOS 18 and later the reader's "…" menu offers **Translate to** the iPhone's first language (with "Stop Translating" while it runs and "Show Original" after), shown only when the article's language (`<html lang>`, else `NLLanguageRecognizer`) differs from it and `LanguageAvailability` doesn't report the pair unsupported. Apple's Translation framework translates the article's blocks in batches through `.translationTask` (so iOS can ask to download the languages); the page fills in as batches return, a banner above the bottom bar shows progress with Cancel, then "Translated from X by Apple on this iPhone" with Show Original, and plain-language errors. Each translated block's text is replaced as plain text (links and emphasis inside it are dropped while the translation shows; images are kept); code is not translated; Show Original restores the original nodes exactly. Swaps keep the block at the top of the screen in place by block index and fraction. Finished translations are saved in a new additive `translations` table in `LocalStore`, keyed by article, installed version and language pair, and deleted with the download, a new content version or the article. Listen keeps reading the original; while a translation shows the page doesn't highlight the spoken sentence and Listen starts from the original text at the block on screen. Search, Spotlight, Reading Context and questions are unchanged (original text). The Reading Context sheet gets a Translate button for the summary, key points and gist (not saved). No Info.plist, entitlement, signing or server changes. Design in [ARCHITECTURE.md](ARCHITECTURE.md#translation-3-december-2026-branch-feattranslate-not-released).
- **Tested (locally, Xcode 27.2, one build at a time).** `swift test` in `ios/ReaderCore`: 156 tests, 0 failures, including 8 new `ArticleTranslationTests` (which blocks are sent, batching order and limits, fingerprint stability and separation, cache applies only to the same blocks, language and script comparison, the offer rule, declared-else-detected source language, block anchor to original-text fraction) and `LocalStoreTests.testTranslationsAreKeptPerVersionAndPairAndGoWithTheDownload` (per version and pair, survives reopening, cleared by a new version, eviction and deletion). New `TranslationScriptTests` runs the page script in a real `WKWebView` with page JavaScript off: block extraction (headings, paragraphs, innermost list items, captions, table cells; no `pre`/`code`), applying translations (text replaced, `lang` set, inline image kept), extraction still returning the original text, the position anchor, and Show Original restoring the exact original HTML and attributes. Unsigned `xcodebuild` builds for generic iOS device and for the simulator: both succeeded. Headless `xcodebuild test` on an iOS 27.2 simulator (iPhone 17): 38 of 38 passed. `ci_post_clone.sh`: project matches the generator.
- **Simulator probe (tested, not committed).** A throwaway test on the iOS 27.2 simulator: `LanguageAvailability().supportedLanguages` lists 47 languages, but `status(from:to:)` returned `.unsupported` for every pair tried (fr→en, fr→en-US, fr-FR→en-GB, es→en, de→fr, en→fr) and `TranslationSession(installedSource:target:)` threw `unsupportedLanguagePairing`. So on this simulator the Translate action stays hidden, and no translation was run anywhere.
- **Not verified.** Any real translation; the system download sheet and what error declining it gives (unknown: the app then says the languages need downloading and shows the system's own description); offline use after the download; how batch translation performs on a long article; the anchoring on real articles and with images; RTL targets; VoiceOver and large Dynamic Type for the banner and menu subtitle; Xcode 16.4 (CI) compile, since it is not installed here (the code uses only iOS 18 Translation symbols outside `#if compiler(>=6.2)`).
- **Owner checks on the iPhone.** (1) Open a downloaded article in another language (e.g. French) with the iPhone in English: "…" shows "Translate to English". (2) Tap it; if iOS asks to download languages, accept; paragraphs should fill in with progress and Cancel in the banner. (3) Scroll mid-article, tap Show Original and Translate again: the same paragraph stays at the top and the second translate is instant. (4) Close and reopen the article in Airplane Mode and translate: instant from the saved translation. (5) Tap Listen while translated: it reads the original from about the paragraph on screen, with no highlight; Show Original brings the highlight back. (6) Reading Context: Translate the summary. (7) An English article shows no Translate action.
 - **Independent review of `4d9eda4` (PR 87): REQUEST CHANGES; fixed in the follow-up commit.**
  - **Blocking: the Reading Context Translate button never appeared.** Its decision ran from a `.task` on a `Group` that was empty until the decision set an offer, so the task never fired (the reviewer confirmed with a probe). The session host was also attached through a `Section` inside the `List`. Now `NoteTranslator` holds the state, `noteTranslation` on the sheet's `List` (keyed on the summary) decides and hosts the one session, and `NoteTranslationSection` only presents. The parts and the offer moved to ReaderCore (`noteParts`, `noteOffer`, tested).
  - **Regional languages could hide Translate** (for example an iPhone set to English (Singapore), or an article declared `pt-PT`): availability is now checked for the identifiers as given, then for the language alone (with its script only where the language has several), and the first supported pair is used (`candidates`/`pairCandidates`, tested).
  - **Overlapping runs after Stop then Translate.** A run generation replaces the stop flag; old runs stop applying, a late batch is kept in memory but not shown, and runs skip blocks already translated.
  - **Words glued at `<br>`.** Block text maps `<br>` to a newline and translated blocks use `white-space: pre-line` (restored by Show Original).
  - **Inline code.** Blocks that are mostly code (at least half their non-whitespace text in `code`/`kbd`/`samp`) stay untranslated; inline code inside other translated blocks is translated as text. README and ARCHITECTURE now say so.
  - **Reload while translated.** A new page load (`ArticleScrollState.onPageLoad`) resets the translator to the original; in-memory translations re-apply at once on Translate.
  - **Checks after the fixes (tested, locally, one build at a time).** `swift test`: 158 tests, 0 failures (2 new: regional candidates and pair order; note parts and offer). `TranslationScriptTests` extended with `<br>` (newline in the block text, `pre-line` applied and removed, original `<br>` restored) and a mostly-code paragraph left out. Unsigned device and simulator `xcodebuild` builds succeeded. Headless `xcodebuild test` on an iOS 27.2 simulator (iPhone 17): 38 of 38 passed. `ci_post_clone.sh`: project matches the generator. Still not verified: any real translation (the simulator reports every pair unsupported), the Reading Context button on a device, and the reload reset (not exercised in a test).
  - **Added owner check.** (8) With the iPhone's language set to a regional English (for example English (Singapore) or English (India)), a French article still shows Translate to English.


### Review follow-ups for the 3 December features (3 December 2026, branch `fix/review-followups`, not merged)

- **What changed.** The non-blocking findings from today's independent reviews, each checked against the code first.
  - **L1 (Listen).** A synthesizer cancel the app didn't make re-synthesises only the sentence currently being synthesised, and only once; a second cancel of that sentence pauses and shows the existing "Audio isn't available right now" notice. A late cancel for an earlier sentence is ignored, so it can't start a second synthesis. Decision in `ListeningSynthesis` (ReaderCore).
  - **I1 (App Intents).** Get Article Text and the plain-text export collect the item, link and summary on the main actor, then read and parse the article file off it.
  - **I2.** `ArticleFilters.savedDate` uses two shared formatters; `SpotlightSync.addedDate` now calls it instead of building its own.
  - **I3.** Spotlight signatures include collections, the note's topics and Done Reading, so the entity stored with each Spotlight item is refreshed when they change (every article re-indexes once after this change). Percent Read is deliberately left out: it changes with every scroll and would re-index constantly, so the Spotlight copy's percentage may be stale. Note: topics come from `AppState.notes` as of the next library reload.
  - **B1 (Prepare).** A run counter: a continued-processing submission that fails after Cancel and a new Prepare leaves the new preparation alone and starts no foreground run beside it; one that succeeds late is withdrawn.
  - **B2.** Long articles left for Private Cloud Compute are skipped by charging runs only while the switch is on and the private cloud status (last checked in the foreground) is available. Entries for articles no longer in the library, or whose content version changed, are pruned when the app schedules a charging run.
  - **B3.** The continued task's progress is monotonic (`NoteBackfill.progressUnits` never returns less than what was shown).
  - **T1 (Translation).** Each run first applies every stored translation, and blocks that another run translated meanwhile are applied instead of only skipped, so a batch that arrived after Stop then Translate is shown.
  - **T2.** Blocks containing a `pre` are not translation blocks.
  - **T3.** The Reading Context translation resets `working` on every exit, including cancellation, so the button can't stay disabled with a spinner.
  - **S1 (Structured notes).** With no finished articles, the plan uses the smaller answer cap (369) and no history budget, and the room goes to the article text (direct limit 2,514 estimated tokens on a 4,096 window, from 1,259); each request's cap follows whether the selected history is empty. `PrivateCloudPolicy.isLong` still uses the with-relations plan (decision: left unchanged to keep this minimal).
  - **S2.** The server generation path updates the Library's note entry only after the note is saved. The same pattern in `LocalAI.removeTopic` was fixed too.
  - **W1.** Skipped as briefed; nothing broken was seen.
  - ARCHITECTURE.md has dated notes at the budget, Notes While Charging, App Intents entity, Listen and Translation sections. README unchanged (no behaviour it describes changed).
- **Tested (locally, Xcode 27.2 on macOS 27.2.1).** `swift test` in `ios/ReaderCore`: 204 tests, 0 failures, including new `ListeningTests.testASystemCancelResynthesisesOnceThenGivesUp` (L1), `SpotlightSyncTests.testTheEntityFieldsSpotlightStoresChangeTheSignatureButReadingProgressDoesNot` (I3), `NoteBackfillTests.testLongArticlesWaitForThePrivateCloudOnlyWhileItIsAllowedAndAvailable` (B2) and `testPreparationProgressNeverStepsBack` (B3), `LocalModelTests.testANoteWithoutHistoryAsksOnlyForTheSmallerAnswer` and new Plan assertions (S1); the existing `savedDate`/`addedDate` tests cover I2. `PrivateCloudTests` and the topic-budget test now expect the no-history cap and plan. `TranslationScriptTests` adds a `div` wrapping a bare `pre`: it is not extracted and stays untouched (T2). `ArticleIntentsTests` awaits the now-async export (I1). Unsigned `xcodebuild` builds for generic iOS device and the simulator: both succeeded. Headless `xcodebuild test` on an iOS 27.2 simulator (iPhone 18 Pro): 41 of 41 passed. `ci_post_clone.sh`: project matches the generator.
- **Not verified.** L1, B1, T1 and T3 are timing paths in app code with no unit test (the synthesizer, `BGTaskScheduler` and Translation sessions can't be driven in tests here); they were checked by reading. B2's availability check uses the status last refreshed in the foreground. The Xcode 16.4 (CI) compile, since it is not installed here; no new SDK symbols are used.

### Release 0.7.0 (build floor 17) (3 December 2026)

- **Version.** `MARKETING_VERSION, BUILD` is `0.7.0`, `17`; the project was regenerated with `/usr/bin/python3 scripts/generate-project.py`. Prepared on 3 December 2026 after the owner said to continue; the `v0.7.0` tag push is recorded separately.
- **What the app build carries** (all merged on 3 December 2026, entries above): interactive widgets, the Up Next widget and Control Center controls (#82); structured AI notes, topics and one-line Library summaries (#81); Listen with lock-screen controls (#84); Shortcuts actions, article export, filters and Undo (#88); notes while charging and Prepare for Offline (#85); Ask Your Library (#86); on-device translation (#87); and the review follow-ups (#89).
- **Permission changes in this build.** `UIBackgroundModes` is `audio`, `fetch`, `processing` (was `fetch`), with two background-task identifiers. No entitlement, signing, team or bundle-ID change.
- **Backend, separate from this build.** Import robustness (#75), extraction in a bounded child process (#78) and the dependency security updates (#83) are merged but **still not deployed** when this entry was written. The app build does not depend on them.
- **Xcode Cloud.** The result of the `v0.6.1` tag build (16) was never confirmed because App Store Connect was signed out; `ci_post_clone.sh` refuses the archive if Xcode Cloud's build number is lower than 17. The result of the `v0.7.0` tag build is recorded after it finishes.
- **Not verified before release.** None of the seven features has run on a physical iPhone: real on-device model output, anything audible in Listen (first check: clipped sentence endings, locked-screen playback), background runs while charging, real translation, widgets, controls, Siri and Shortcuts. The TestFlight build on the owner's iPhone is the first such check.

### Backend deploy and `v0.7.0` tag (3 December 2026)

- **Tag (done, result not seen).** #90 merged as `dff6752`; the owner said "tag it" and `v0.7.0` was pushed on `dff6752`. The Xcode Cloud build result was **not observed**: App Store Connect was signed out in the browser. The `v0.6.1` build (16) is likewise still unconfirmed.
- **Backend deploy (reported, from Northflank).** Under the owner's 13 November authorization, build `playful-hand-7334` of `dff6752` was started manually from the service's Commits page and deployed to `reader-api` by the existing deploy-on-build setting (deployment `reader-api-699f6d6d76`). The service showed Running 1/1, 1/1 health checks passing, 0 restarts, about 153 of 512 MB memory two minutes after start. The previous deployment was `1489841` (`married-grass-6826`).
- **Live checks (tested).** `/health` returned 200 `{"ok":true}`, anonymous `/v1/library` 401, OAuth protected-resource discovery 200.
- **What this deploy brings.** Import robustness (#75), extraction in a bounded child process (#78) and the dependency security updates (#83). No migration and no new required environment variable since `1489841`.
- **Not verified.** No real import was run against the new backend; memory under a heavy page and the `Import failed` log codes have not been looked at in production.

### Reader typography and text-anchored position (8 December 2026, branch `feat/reader-typography`, not merged)

- **What changed (issue 92, rows 1–2; device only, no backend change).**
  - **Typography panel.** The reader's Text and Theme sheet gets a Typography section (`ReaderTypographyViews.swift`, one small view per control): font (New York, San Francisco, Rounded, Monospaced; system fonts, nothing bundled), line spacing (Compact 1.4, Standard 1.6, Relaxed 1.85), width (Narrow 30em with 32px margins, Standard 36em/18px, Wide 44em/10px) and Justify Text. Standard values equal the previous fixed style. Settings are `@AppStorage` like the other reader settings, passed to the web view through the environment, and applied by the existing style script in place, with no reload. Headings and the reader's header stay start-aligned when justified. Paging's one-line overlap uses the chosen line height.
  - **Black theme.** `ThemeTokens.black`: Dark's inks on `#000000`, Dark native controls; offered in both theme pickers (reader sheet and Settings). Dark's inks were measured on `#111111` (entry of 14 October 2026); on black every ratio is higher, not re-measured.
  - **Text anchor.** `ReadingAnchor` (ReaderCore): block index among `p, h1–h6, li, blockquote, pre, figure` (outside the reader's header and footer) at the line under the top bar, plus the fraction through that block. A restyle (text size, Dynamic Type, Bold Text, font, spacing, width, theme) captures it before changing styles and scrolls back to it, in one script. Each position save records it locally as `meta` `anchor:<id>` with the fraction saved at that moment; on opening it is used only while the saved fraction still equals that value, so listening, sync or another position change fall back to the fraction. The synced `progress` and the local `position:<id>` are unchanged. Inside the header (fraction 0) no anchor is used.
  - The reader view (`Views.swift`) changes only by the new section, the Black tags, `.readerTypography()` and two arguments to `ArticleWebView`. ARCHITECTURE.md and README.md have dated notes.
- **Tested (locally, macOS 27.2.1, one build at a time).** `swift test` in `ios/ReaderCore`: 212 tests, 0 failures, including new `ReaderTypographyTests`, `ReadingAnchorTests` and `LocalStoreTests.testReadingAnchorIsLocalAndFollowsOnlyItsOwnPosition`. Headless `xcodebuild test` on an iOS 27.2 simulator (iPhone 17): 42 of 42 passed. `ArticleWebViewTests` now checks that the same paragraph stays at the top across text-size, accessibility-size and Bold Text changes (the old check, the same scroll fraction ±0.02, no longer holds by design), that themes including Black keep the fraction, and in a new test that font, spacing, width and justification apply without a reload, keep the paragraph, record an anchor with the saved fraction, and bring the same paragraph back when the article is reopened at a different width and spacing. The first run of that test showed the web view did not restyle when only its own `@AppStorage` values changed; passing them through the environment fixed it (second run passed). Unsigned device and simulator `xcodebuild` builds succeeded; `ci_post_clone.sh`: project matches the generator. Type-check timing with `-warn-long-function-bodies`/`-warn-long-expression-type-checking`: no new function over 100 ms; the reader's `body` measured 68–70 ms with the change against 84–190 ms without it in alternating runs on a loaded Mac (noise, no regression seen).
- **Not verified.** Nothing visual has been looked at: no simulator screenshots or device use of the sheet, the fonts, justification, the Black theme, or the largest text sizes in the sheet. The Xcode 16.4 (CI) compile, which is not installed here. Anchor restore after the bars' height is first measured late on open (the restore re-runs while still restoring; a measurement after it finished would shift by the bar height) and in articles whose content changed after re-download (the index could then point at a different block) were checked by reading only.
- **Review follow-up (8 December 2026).** Independent review of `ba0a00a` requested changes. (Medium) A second restyle that started before the first one's reply (for example dragging the text-size slider across steps) restored the anchor the article was opened at, so the reader jumped back. Each style script now keeps its target anchor on the page, and an overlapping restyle reads it there (scripts run in order); the app-side copy is only used for re-measuring after a reply. (Low) The reopen check could pass by fraction alone; it now reopens with larger text as well, asserts the anchor was used, and asserts the fraction alone would have landed more than 50 pt away. A new step in the same test opens anchored, scrolls elsewhere, and runs two restyles back to back; the paragraph being read must stay.

### App Intents descriptions rejected by App Store Connect (8 December 2026)

- **Cause (observed in App Store Connect).** The `v0.7.0` Xcode Cloud build (17) compiled, archived and exported, then App Store Connect refused the upload with four errors `90626: Invalid Siri Support`: App Intent descriptions "cannot contain" "iphone" or "apple". The affected descriptions were Ask Your Library (#86), Listen to Article (#84) and the article query's find description (#88). Build 17 never reached TestFlight.
- **Fix.** The three descriptions now say "on this device" / "the on-device model" instead. Dialogs and error messages are not descriptions and are unchanged.
- **Guard.** `scripts/check-intent-metadata.py` reads the App Intents metadata Xcode compiles into the app (`Metadata.appintents/extract.actionsdata`) and fails on "iPhone", "iPad" or "Apple" in any description; `checks.yml` runs it after the device build. Tested: against a build of the old wording it reported the same three descriptions and exited 1; against an unsigned device build of this change it checked 14 description strings and found none.
- **Not verified.** That App Store Connect accepts the next upload; the rule's full word list is not published, so other words may also be refused.

### Release 0.7.1 (build floor 18) (8 December 2026)

- **Version.** `MARKETING_VERSION, BUILD` is `0.7.1`, `18`; the project was regenerated with `/usr/bin/python3 scripts/generate-project.py`. The owner agreed on 8 December 2026 to tag 0.7.1 once the description fix merged; the `v0.7.1` tag push is recorded separately.
- **Why.** The `v0.7.0` build (17) was refused by App Store Connect (error 90626, App Intent descriptions containing "iPhone" or "Apple"; entry above). The tag `v0.7.0` is already used, so the same app ships as 0.7.1.
- **What the app build carries.** Everything listed for 0.7.0 (the 3 December features #81, #82, #84–#89), plus the description fix and its CI check (#95). The dompurify lockfile update (#96) is backend-only and not deployed.
- **Xcode Cloud.** Build 17 exists (refused at upload), so Next Build Number should be 18 or higher; `ci_post_clone.sh` refuses the archive if it is lower. The result of the `v0.7.1` tag build is recorded after it finishes.
- **Not verified before release.** Everything listed as unverified for 0.7.0: none of the seven features has run on a physical iPhone. Whether App Store Connect accepts this upload is known only after it.

### Reader tools: find, image viewer, in-app browser, screen awake, end-of-article card (8 December 2026, branch `feat/reader-tools`, not merged)

- **What changed (issue 92, rows 3–7; device only, no server change).**
  - **Find in Article.** The web view has `isFindInteractionEnabled`; the reader's "…" menu has Find in Article, which shows the system find bar. Page JavaScript stays off.
  - **Image viewer.** Tapping an article image (not one inside a link) opens it full screen on black: pinch from 1x to 4x, double-tap to zoom in at the point or back out, Close, and Share Image. VoiceOver reads the image's alt text ("Image" without one); Escape closes. The tap is hit-tested from Swift with `elementFromPoint` through `evaluateJavaScript`, and only the article's own downloaded files (same folder as `article.html`) open.
  - **In-app browser.** Tapped http(s) links open in `SFSafariViewController` instead of leaving the app; other links still do nothing, and holding a link still offers Save to PageStash. A link tap no longer also toggles the bars (WebKit can report the link before the tap recognizer fires).
  - **Keep Screen On.** A new Settings switch (Reading, on by default). While an article is open, or Listen is playing, with the app in the foreground, the idle timer is disabled; it is handed back when the reader closes, playback pauses or stops, the app goes to the background, or the switch is turned off.
  - **End-of-article card.** Under Done Reading, a "Next Article" card names the first Up Next article other than the open one (the same `LibraryQueries.upNext` ranking as the widgets and What to Read Next) and opens it in place. Left out when there is none; on archived articles it shows without Done Reading.
  - Decisions are in ReaderCore `ReaderTools` (link routing, local-image check, screen-awake rule, next article); app code in `ios/OfflineReader/ReaderTools.swift`, with small edits to `ArticleWebView.swift`, `Views.swift` and `ListeningPlayer.swift`. No Info.plist, entitlement, signing or version change.
- **Tested (locally, Xcode 27.2 on macOS 27.2.1, one build at a time).** `swift test` in `ios/ReaderCore`: 208 tests, 0 failures, including 4 new `ReaderToolsTests`. New `ReaderToolsWebTests` in a real `WKWebView`: the footer's Done Reading and Next Article links (href, text, label), find enabled, and the image hit-test script returning the plain image's file and alt text (which loads as a `UIImage`) and nothing for an image inside a link. Unsigned device build with `-warn-long-function-bodies=100 -warn-long-expression-type-checking=100`: succeeded, no warnings in changed files. Headless `xcodebuild test` on an iOS 27.2 simulator (iPhone 17e): 42 of 42 passed; one earlier run on the same code had `ArticleWebViewTests.testLongHeaderScrollAndFontThemeRestoration` fail a position tolerance (0.30 against 0.45) while the preview app was running on that simulator, and it passed on rerun with the app stopped.
- **Simulator check (tested, `--preview-library` under the preview bundle identifier, iPhone 17e / iOS 27.2).** Find in Article appears in the menu and shows the find bar with the keyboard; the end-of-article card appears under Done Reading and Next Article opened the other synthetic article; a web link opened `SFSafariViewController` and Close returned to the reader; the email link did nothing and left the bars alone; Settings shows Keep Screen On. Typing in the find bar was not completed (simulator input lagged badly).
- **Not verified.** The image viewer on screen (the preview articles have no downloaded images), its zoom, share sheet and VoiceOver; find results; whether the screen actually stays on (the idle timer can't be observed here); dark and sepia themes and large text for the card; Xcode 16.4 (CI) compile.
- **Independent review of `6488e50` (PR 93): REQUEST CHANGES; fixed in the follow-up commit.**
  - **Medium: the screen could stay on after returning to the app.** `ScreenAwake` re-checked on `willEnterForeground`, when the app state still reads `.background`, so after a lock or app switch the idle timer was never disabled again for that reading session. It now re-checks on `didBecomeActive` (and still on `didEnterBackground`).
  - **Low: presenting over the reader closed it.** Confirmed on the simulator with a temporary log line (removed): opening a web link ran the reader's `onDisappear` (position save, reload, sync, Keep Screen On released). The in-app browser and the image viewer are now presented `.overFullScreen`; after the change the same link opened and closed the browser without `onDisappear`. The image viewer path was not exercised (no images in the preview library).
  - **Low, left as is:** if the image hit-test reply arrives after the 0.3 s bar toggle has run, the bars toggle and the viewer opens. Cosmetic; a fix needs the toggle to wait for the reply.
  - **Seen, cause not found:** after closing the in-app browser on the (heavily loaded) simulator, the reader's bars were hidden; one tap brings them back.
  - **Checks after the fixes (tested, locally).** `swift test` 208 tests, 0 failures; unsigned device build succeeded; headless `xcodebuild test` on iPhone 17e / iOS 27.2: 42 of 42 passed; `ci_post_clone.sh`: project matches the generator. The `ReaderScreen` body's type-check time was compared with `origin/main` under the same load at a 50 ms threshold: 143 and 79 ms against 106 and 68 ms (noisy, machine load average about 20–40).
- **Second review follow-up (8 December 2026).** Delta review of `19e6197`: APPROVE, with one cosmetic finding fixed here: under `.overFullScreen` the reader kept control of the status bar, so the clock was dark on the black image viewer in Light and Sepia. The viewer and the in-app browser now set `modalPresentationCapturesStatusBarAppearance`. Compiled only; not seen on screen.

### Listening queue and sleep timer (8 December 2026, branch `feat/listen-queue`, not merged)

- **What changed.** Issue 92 rows 8 and 9, device only. Starting Listen on an article queues the downloaded articles of Up Next after it (`SystemIntegration.upNext`, the Up Next widget's `LibraryQueries.upNext` order), built in memory at start (`ListeningQueue`, ReaderCore). When an article ends, the next one plays from its saved reading position, which serves as the per-article listen offset (a finished one starts again). Remote next/previous track (MediaPlayer on iOS 17–26, the NowPlaying `MediaSession` on iOS 27, never both) now change article instead of sentence; 15 s skips and scrubbing are unchanged; the reader's own controls keep previous/next sentence. An article that fails to start is skipped with no alert. The Library's Now Listening row (the mini player) gains Next Article, and a reader showing another article than the one playing shows that row in a capsule. Settings > Listening > Archive When Finished (`listenArchiveOnFinish`, default off) archives an article Listen reads to the end (`ListeningFinish.plan`). A sleep timer menu (moon) in the listening controls: Off, 15/30/45/60 minutes of listening (`ListeningSleepTimer`: only time that played counts; the volume fades over the last 10 s, then playback pauses and Now Playing shows the pause) or End of Article (stops instead of moving on). Design in [ARCHITECTURE.md](ARCHITECTURE.md#listening-3-december-2026-branch-featlisten-not-released).
- **Decisions made for the owner.** The listen offset is the existing reading position rather than a second stored offset, so Listen and reading never disagree about where an article is. The queue holds only downloaded articles, so Next is never offered when nothing would play; an article downloaded after listening starts joins the next time Listen is started. Minutes count listening time, not wall-clock time. The minutes timer pauses (resumable); End of Article stops listening as the end of the queue always has. Previous track always goes to the previous article (no "restart this article first" rule). Seven controls fit the reader's capsule by removing the 4-point spacing between 44-point targets.
- **Info.plist and project.** No Info.plist key, capability or entitlement change. The project was regenerated with `/usr/bin/python3 scripts/generate-project.py` for the new `ListeningQueueViews.swift`.
- **Tested (locally, Xcode 27.2 on macOS 27.2.1).** `swift test` in `ios/ReaderCore`: 211 tests, 0 failures, including 7 new `ListeningQueueTests` (queue order and de-duplication, order taken from `LibraryQueries.upNext`, nearest-first candidates both ways, one-article and empty queues, the finish plan with and without archiving and the end-of-article timer, the sleep timer counting only played intervals across a pause and a long suspended gap, the fade volume and expiry, option labels and spoken states). Unsigned `xcodebuild` builds for generic iOS device and for the simulator, both with `-warn-long-function-bodies=100 -warn-long-expression-type-checking=100`: both succeeded, with no long-body warning in any listening file (the warnings reported are in files this change does not touch). With `-quiet`, xcodebuild also printed "the following command failed with exit code 0 but produced no further output" while exiting 0. The simulator build also succeeded with the NowPlaying gate temporarily forced off (`compiler(>=99)`), so the MediaPlayer-only path, with its new next/previous track commands, compiles. Headless `xcodebuild test` on an iOS 27.2 simulator (iPhone Air): 41 of 41 passed. `ci_post_clone.sh`: project matches the generator.
- **Not verified.** Anything audible: no speech was played, so auto-advance, the fade, the sleep pause, and resuming an article from where it was left were not heard. Lock Screen, Control Center, headphone and CarPlay next/previous track (on iOS 17–26 the system may show the 15 s skip buttons rather than track buttons when both are enabled; headphones and CarPlay are expected to send next track), the iOS 27 `MediaSession` next/previous, the timer ticking while the app is in the background, archiving on finish against a real library, and the mini player and seven-control capsule on screen (no simulator UI was driven, so VoiceOver, the largest Dynamic Type sizes and a 375-point screen are unchecked). Xcode 16.4 (CI) was not available; no new SDK symbols are used.
- **Owner checks on the iPhone.** (1) With three downloaded unread articles, start Listen near the end of one: the next should start by itself, and the Library's Now Listening row should show its title. (2) Next track on the Lock Screen, headphones or CarPlay: the next article starts; previous track goes back to the first, resuming where it was left. (3) Turn on Settings > Listening > Archive When Finished and let a short article end: it moves to the Archive. (4) Set the sleep timer to 15 minutes: after 15 minutes of listening the voice fades out and playback pauses, with the Lock Screen showing paused; play continues. (5) Set End of Article: listening stops when the article ends instead of moving on. (6) Remove an article's download while it is queued: Listen skips it without an alert.

### Highlights, notes and Markdown export (8 December 2026, branch `feat/highlights`, not merged)

- **What changed.** Issue 92 rows 11 and 12, device-only.
  - **ReaderCore.** `Highlights.swift`: `Highlight` (quote, 48-unit context each side, position hint, note), `HighlightAnchoring` (indexed-text rules matching the page script, re-finding by quote plus context then nearest position, overlap/touch merging, combined notes, reading order) and `HighlightExport` (Markdown and a safe file name). `LocalStore`: additive tables `highlights` and `article_notes`, save-with-replace in one transaction, delete, article note (empty removes it); both are deleted with the article (local delete and server tombstone), not with the download.
  - **App.** New `ReaderHighlights.swift` (`ReaderHighlighter`, the page script, `ReaderWebView` with Highlight and Add Note in the selection menu, the tap menu with Copy, Add/Edit Note, Remove) and `HighlightViews.swift` (the Highlights and Notes sheet with article note, jump, swipe and context actions and Export as Markdown; the note editor). Painting uses the CSS Custom Highlight API (iOS 17.2+); on iOS 17.0–17.1 highlights are stored, listed, exported and jumped to but not drawn, and the sheet says so. Remove has Undo (the reader's undo manager). Highlight isn't offered while a translation shows; highlights are redrawn when the original returns.
  - **Shared files, kept small.** `ArticleWebView.swift`: a `highlighter` property, `ReaderWebView` in place of `WKWebView`, one `pageLoaded()` call after `didFinish`'s present, and a hit check in `toggleBars` that cancels the bar toggle when a highlight was tapped. `Views.swift`: the held `ReaderHighlighter`, the menu item (readable articles only), the web view argument and the `.readerHighlights` modifier. Project regenerated with `/usr/bin/python3 scripts/generate-project.py` (two new app files, one new test file). No Info.plist, entitlement, signing or version change.
  - **Decisions made for the owner.** Highlight colour is one translucent yellow for every theme (checked by arithmetic for contrast with the dark theme's ink, not by eye). No fuzzy re-finding when the passage's own words change; such highlights are listed as not found. Highlights and notes are kept when a download is removed or evicted and deleted with the article. Markdown is a separate export (the plain-text `Transferable` export has no Markdown path; `UTType` Markdown isn't used, the share sheet gets a `.md` file). Re-export over an existing file is not implemented: there is no place the app writes into an existing file, so only the marked `<!-- pagestash:highlights -->` section is generated for a later sync.
- **Tested (locally, Xcode 27.2, macOS 27.2).** `swift test` in `ios/ReaderCore`: 217 tests, 0 failures, including 13 new in `HighlightsTests`: re-finding after a re-extraction-like change (new paragraph in front, spacing, straight versus curly quotes, a soft hyphen and zero-width space inside the passage, a different dash), typography (unchanged text gives the same span), a repeated quote told apart by context after text is added in front, identical repeats falling back to position, emoji in the quote and an emoji cut at the context edge (no broken characters; still found after the emoji in front is removed), a missing quote, merging (overlap, touch, inside, clear, spanning two), combined notes, reading order, the Markdown output (exact text) and file names, and storage (save, replace, edit, article note, survives download removal and reopen, deleted with the article and by a server tombstone). New `HighlightScriptTests` (app, real `WKWebView` with page JavaScript off): the page's indexed text equals ReaderCore's UTF-16 view with emoji; a programmatic selection of the second "the same phrase" gives the right offsets and is cleared; an emoji selection agrees with Swift's offsets; two spans paint (`CSS.highlights` size 2); `textOf`, `hit` (inside and outside) and `scroll` work; and `ReaderHighlighter` end to end: Add Note opens the editor, a note saves trimmed, an overlapping selection merges into one stored highlight keeping the note, a re-extracted page (new paragraph, other markup) finds and paints it again, the Markdown has it, Remove deletes it and Undo restores it. Unsigned `xcodebuild` builds for generic iOS device and the simulator with `-warn-long-function-bodies=100 -warn-long-expression-type-checking=100`: both succeeded; no new function over the limit. `ReaderScreen.body` measures 66 ms against 70 ms on `origin/main` at a 30 ms threshold (same within noise) and touched 100–113 ms in cold full builds, as it does without this change. Headless `xcodebuild test` on an iOS 27.2 simulator (iPhone 18 Pro Max): 43 of 43 passed. `ci_post_clone.sh`: project matches the generator.
- **Not verified.** That the system shows Highlight and Add Note in the text-selection menu (relies on `WKWebView.buildMenu(with:)` with `UIMenuSystem.context`, which a unit test can't open), the tap menu's presentation, the sheets' look in Light, Sepia, Dark and at accessibility sizes, and VoiceOver: no simulator session was granted for a visual check and nothing has run on a physical iPhone. iOS 17.0–17.1 behaviour (no CSS highlights) was reasoned, not run. The Xcode 16.4 (CI) compile, since it isn't installed here; the APIs used (`UIEditMenuInteraction`, `UIMenuBuilder`, `ShareLink`, `MainActor.assumeIsolated`) are iOS 16–17 and need no SDK gating.

#### Review follow-up for highlights (8 December 2026, same branch)

- **What changed.** (1) Show Original sets the translator's phase before it sends the script that restores the original nodes, and `@Published` sends before the value is set, so the highlighter redrew while those nodes were still detached; a highlight crossing a link, emphasis or a paragraph boundary stayed invisible until reload. The highlighter now handles phase changes on the next main-queue turn (`receive(on: DispatchQueue.main)`), which queues the redraw behind the restore. (2) A tap on a link inside a highlight could both open the link and show the highlight's menu, depending on the order of replies; the page script's hit test now returns nothing when the tapped element is inside `a[href]`. (3) Not changed (optional finding): Highlight or Add Note on a selection only in the reader's header (title, byline) still does nothing.
- **Tested.** New `HighlightScriptTests.testAHighlightAcrossNodesReturnsAfterShowOriginalAndItsLinkStaysALink`: a highlight from the first paragraph (across a link and `em`) into the second; a hit on the link returns nothing and a hit on the emphasis names it; after the translation script swaps both paragraphs and Show Original is simulated in the translator's order (phase, then restore script), the highlight is drawn again with its full text. With the old immediate redraw this test failed (painted nothing); with the fix it passes. `swift test`: 217 tests, 0 failures. Headless `xcodebuild test` on an iOS 27.2 simulator (iPhone 18 Pro Max): 44 of 44 passed. Unsigned device build succeeded. `ci_post_clone.sh`: project matches the generator.
- **Not verified.** As above: the selection menu items and the tap menu on a device (a synthetic long-press in the simulator shows no edit menu, even on `main`).

### Release 0.7.2 (build floor 19) (8 December 2026)

- **Version.** `MARKETING_VERSION, BUILD` is `0.7.2`, `19`; the project was regenerated with `/usr/bin/python3 scripts/generate-project.py`. The owner said on 8 December 2026 to keep going, which was taken as agreement to tag 0.7.2 for internal TestFlight once the reader work merged; the `v0.7.2` tag push is recorded separately.
- **What the app build carries** (all merged on 8 December 2026, entries above), from issue #92 rows 1–12: the typography panel, Black theme and text-anchored reading position (#94); find in article, image viewer, in-app browser, Keep Screen On and the end-of-article card (#93); the listening queue, mini player Next, Archive When Finished and sleep timer (#97); highlights, notes and Markdown export (#99). Plus everything in 0.7.1.
- **Xcode Cloud.** Build 18 was the last, so Next Build Number should be 19 or higher; `ci_post_clone.sh` refuses the archive if it is lower. The result of the `v0.7.2` tag build is recorded after it finishes.
- **Not verified before release.** None of the four changes has run on a physical iPhone. Seen on the simulator with preview data: the typography panel applying Black and a font change live with the paragraph kept; find bar, in-app browser and the next-article card (#93 builder); the Highlights and Notes sheet. Not seen anywhere: the Highlight / Add Note selection-menu items (the simulator shows no edit menu on a synthetic long press, even on builds without highlights), the image viewer with a real image, anything audible in the listening queue or sleep timer, track buttons, and the screen actually staying on.

### Library management and AI settings (8 December 2026, branch `feat/library-management`, not merged)

- **What changed (issue 92, rows 13 and 17; device only, no backend change, no new synced field).**
  - **Favourites.** A star stored on this iPhone only (`LocalStore` `meta` rows `favourite:<id>`), from a row's leading swipe and context menu and the reader's **…** menu; favourite rows show a small star next to the chevron.
  - **Sort orders.** Newest Saved (default, the previous order), Oldest Saved, Shortest First, Longest First, in the Library's sort and filter menu (which is now always shown, and moved with its pickers from `Views.swift` to `LibraryManagement.swift`). Reading time is the existing word-count estimate; articles without one (not downloaded) come last in both length orders.
  - **Quick filter chips.** Favourites, Unread (not started: synced progress 0) and Under 10 min (at most 9 whole minutes; not-downloaded articles are left out, as in Shortcuts) as toggle chips in the list's first row; chosen chips narrow together; an empty result says which filters matched nothing and offers Clear Filters. Logic: new `ArticleFilters.Criterion` cases `.favourite` and `.started` and `LibraryArrangement` (ReaderCore), on top of `ArticleFilters.sorted`.
  - **Multi-select.** Select Articles in the menu; Select All/Deselect All, an "N Selected" title and Done replace the Library's bar items; the bottom bar has Favourite (or Remove Favourite when all are favourites), Add to Collection, Archive (Move to Library in Archive) and Delete (to Trash through the same `ItemPatch(trashed: true)` path). Archive and Delete show an Undo banner and register shake to undo; bulk edits run one reload and one sync.
  - **AI settings.** Settings → AI: **AI Features** (on by default) and **Note Language**. Off stops and hides Reading Context (reader menu and header), Library row lines and topics (filter and search), notes while charging (no request; a running one stops at its next gate), the notes part of Prepare for Offline, Ask Your Library, and in Shortcuts Ask PageStash and Get Reading Context (both now say AI features are off), topics in Find Articles and Get Unread Articles, and the summary in exported article text. Stored notes are kept, hidden. The Reading Context and Notes While Charging sections are hidden while it is off. Note Language offers the article's language (default) and the languages `SystemLanguageModel.default.supportedLanguages` lists, one per written language; the choice is passed to the final note prompt.
  - **Shared files.** `Views.swift`: the Library's toolbar moved unchanged into a `@ToolbarContentBuilder` property (so it can step aside while selecting), `LibraryList` gains four state properties, one `arrange` call, the chip row, the empty-state view, the star, two Favourite buttons and the selection modifier; the reader menu gains one Favourite button; Settings swaps `ReadingContextSettings()` for `AISettingsGroup()` and drops the separate `ChargingNotesSettings()` line (it now sits in that group). `AppState.swift`: `favourites` and the AI guards. Small guards in `LocalAI`, `BackgroundNotes`, `LibraryQuestionAI`, `AskLibraryIntent`, `ArticleIntents`; `LocalModels.noteLanguages()` in `AppleModel.swift`. No Info.plist, entitlement or capability change; the regenerated project only adds the new files.
  - **Not built.** Collection rename and delete: collections are synced server state, so they are left for a change that touches the server.
- **Tested (locally, macOS 27.2.1, Xcode 27.2, one build at a time).** `swift test` in `ios/ReaderCore`: 223 tests, 0 failures, including 11 new `LibraryManagementTests` (default and length sorts with unknown reading time last, chips alone and together, `.favourite`/`.started` criteria, the bulk Favourite rule, the bulk collection rule, favourites persisting across reopening and never creating synced edits, the AI switch default, language folding (Chinese scripts kept apart, regions merged), fallback for an unsupported saved language, and the chosen language reaching the note request through `LocalReadingContext.write`). Unsigned `xcodebuild` builds for generic iOS device and the simulator: exit 0; `check-intent-metadata.py`: 14 descriptions, 0 rejected. Headless `xcodebuild test` on the iOS 27.2 iPhone 17e simulator: 42 of 42 passed. `ci_post_clone.sh`: project matches the generator. With `-warn-long-function-bodies=100 -warn-long-expression-type-checking=100` no function in the new or changed code was reported; `ReaderScreen.body` (not changed here) measured 136–183 ms in two runs, as before this change it is near the limit.
- **Seen in the simulator (`--preview-library`, iPhone 17e, iOS 27.2, light and dark).** Chips, Unread narrowing to the unstarted article, Select Articles entering selection, row taps and the selection circles each selecting once (a row tap first opened the reader in selection mode; fixed so the row's button selects while editing), "N Selected", bulk Favourite adding stars, bulk Delete emptying the list with "Moved 2 articles to Trash" and Undo restoring both, Settings → AI listing the simulator model's languages (Chinese Simplified and Traditional, Danish, Dutch, English, French, German, Italian, Japanese, Korean, Norwegian Bokmål and more) and saving French, and AI Features off hiding the Reading Context and charging sections, the Library row line, Ask Your Library in the **…** menu and Reading Context in the reader's menu, which showed Remove Favourite.
- **Not verified.** The Xcode 16.4 (CI) compile, which is not installed here. A note actually written in the chosen language by Apple's real model (no note was generated). Shortcuts and Siri behaviour with the switch off (by reading only). A charging or Prepare for Offline run stopping when the switch is turned off mid-run (by reading only). VoiceOver, the largest text sizes, Sepia and Black themes for the chips and selection bar, swipe actions and context menus (not exercised in the simulator), the Archive list's Move to Library bulk action, and any physical device.
- **Review follow-up (8 December 2026).** Independent review of `5605b01` approved with low findings, fixed on top:
  - Select Articles and Done now clear the selection (the List keeps its selection binding outside selection mode, so a stale selection could have been included in a bulk action).
  - A bulk edit tries each article on its own; one that fails no longer stops the rest, the status line shows the first error, and the Undo banner and shake to undo name only the articles that changed (no banner or success haptic when none did). Bulk Add to Collection does the same.
  - Deleting an article permanently, here or by a synced tombstone, removes its `favourite:<id>` row (new test `testPermanentDeleteDropsTheFavourite`; Trash keeps the star so Restore brings it back).
  - Prepare for Offline's footer says it doesn't write notes while AI features are off.
  - The note prompt names a script in parentheses ("Write every field in Chinese (Simplified Han)") instead of the display name's comma.
  - The reader menu's Favourite item was kept: it is one `FavouriteButton` (a separate view) inside `readerToolbar(_:offline:)`, which is type-checked on its own, not in `ReaderScreen.body`. Measured with `-debug-time-function-bodies` in three alternating simulator builds without and with that line: `readerToolbar` 28.3, 26.7, 26.5 ms without and 26.5, 27.8, 27.1 ms with; `ReaderScreen.body` 73.1, 66.6, 65.8 ms without and 66.1, 66.7, 67.3 ms with (no difference beyond noise).

### `v0.7.1` and `v0.7.2` tags and their builds (8 December 2026)

- **`v0.7.1` (observed in App Store Connect).** Release PR #98 was merged as `652b393` while its pull-request iOS check showed failed: GitHub had cancelled that job before any step ran ("The job was not acquired by Runner of type hosted ... capacity constraints"), and the merge command read the check through a pipe that hid the failure. The content was the version bump on top of #95, whose head had passed iOS CI. Main's own push run on `652b393` then passed (backend and iOS), and only after that was `v0.7.1` pushed on `652b393`. Xcode Cloud build 18 (Xcode 27.2): Archive succeeded with 5 warnings; App Store Connect showed 0.7.1 (18) **Complete** under Build Uploads, and the post-action **TestFlight Internal Testing** succeeded. Installs on the owner's iPhone were not observed.
- **`v0.7.2` (partly observed).** Release PR #100 was reviewed and passed CI, was merged as `06bd9d7`, main's push run passed, and `v0.7.2` was pushed on `06bd9d7`. Xcode Cloud's GitHub check for the archive reported success with 5 warnings (the same check carried the upload error for 0.7.0). App Store Connect was signed out in the browser afterwards, so the Build Uploads status of 0.7.2 (19) and the TestFlight Internal Testing post-action were **not observed**.
- **Process note.** Merges are now gated on reading each check's conclusion directly, not through a pipe. Cancelled iOS jobs with no steps are GitHub runner capacity, not code; they are rerun, and only a few PRs' CI runs are kept in flight at once.

### Cited passages and translation choices (8 December 2026, branch `feat/cited-passage-translation`, not merged)

- **What changed.** Issue 92 rows 15 and 16, device only, plus one follow-up from the highlights review.
  - **Cited passage (15).** An Ask Your Library citation now carries the supplied passage of that article closest to the answer (`CitedPassage.best`, ReaderCore; before, always the first) and whether it is the article's own text (`quotable`; a gist is not). Tapping a quotable source asks the next reader of that article to open at it (`ReaderHighlighter.requestCitation`). The highlighter finds it with the highlights' matcher (`CitedPassage.locate` on `HighlightAnchoring`: whole passage, then its sentences of 20+ characters, closest to the answer first), and after the saved position is restored (one added line in `ArticleWebView.swift` calls `restoredPosition()`) draws it as CSS highlight `reader-cited` (blue), scrolls it a quarter of the way down and clears it after 4 seconds. If it isn't found, the article stays at its saved position and a dismissible notice under the top bar says so. The guided-generation schema, answer cap and partial-answer handling are unchanged. Reading Context answers about one article don't cite passages, so nothing changed there.
  - **Translation choices (16).** Reader menu > **Translation Options**: **Translate Into** (Apple's `LanguageAvailability().supportedLanguages`, under "Default: <first iPhone language>"; `UserDefaults` `translationTarget`, also used by the Reading Context sheet's Translate) and **Bilingual View** (`translationBilingual`: each translation in a bordered span under its original paragraph; toggling re-applies at once). On iOS 26.4+ (compiled with Swift 6.3+), blocks with links, bold or italic go to Apple as `AttributedString` requests and returned links (http(s) only) and emphasis are rebuilt in the page; otherwise plain text as before. Formatted runs are cached beside the text (`ArticleTranslation.Stored.runs`, optional; old caches decode). Highlight stays disabled while either view shows; the highlighter's phase subscription is unchanged.
  - **Highlights follow-up.** The page script's `hit` returns nothing when the tap is inside an `img`, so the image viewer opens instead of the highlight menu.
  - **Files.** ReaderCore: new `CitedPassage.swift`; `LibraryQuestion.swift` (`Source.quotable`, `Citation.passage`/`quotable`); `ArticleTranslation.swift` (`targets`, `choices`, `Run`, `normalizedRuns`, `attributed`, `runs`, `Stored.runs`). App: `ReaderHighlights.swift`, `HighlightViews.swift` (notice), `AskLibraryView.swift`, `TranslationViews.swift`, one line in `ArticleWebView.swift`. `Views.swift`, `AppState.swift` and `ReaderScreen.body` are untouched. No new app source files, so the project is unchanged (generator re-run: identical). No Info.plist, entitlement, signing or version change.
- **Decisions made for the owner.** The cited passage is picked deterministically from what the model was given, not asked of the model as a quote: verbatim by construction, no extra tokens in the 4,096-token window, and no new partial-output case. The highlight fades after 4 seconds; the scroll counts as reading, so the saved position follows it. A failed match keeps the reader where they left off. The language list shows Apple's identifiers as given (for example both "Arabic (Saudi Arabia)" and "Arabic (United Arab Emirates)"). Translation Options appears once the article's language is known, even when it matches the iPhone's, so a different target can be chosen. Formatting is gated at Swift 6.3 because `Request(sourceText: AttributedString)` and `attributedTargetText` are iOS 26.4 SDK symbols.
- **Tested (locally, Xcode 27.2, macOS 27.2).** `swift test` in `ios/ReaderCore`: 245 tests, 0 failures, including new `CitedPassageTests` (4: the passage closest to the answer; the whole passage found across spacing, curly quotes and dashes; a sentence found when an undecoded entity breaks the whole passage; short sentences not tried alone, missing passages nil), `LibraryQuestionTests.testACitationCarriesThePassageNearestTheAnswer` and `quotable` checks, and 4 in `ArticleTranslationTests` (formatted runs stored and an older cache decoding, chosen target first and an English article offered in German, menu choices named/sorted/unique, whitespace normalization of runs, runs round-tripping through `AttributedString` with non-web links dropped). App tests in a real `WKWebView` with page JavaScript off: `HighlightScriptTests.testATapOnAnImageInsideAHighlightIsNotAHit`, `testACitedPassageIsDrawnAfterTheRestoreAndAMissingOneIsReported` (nothing drawn before the restore, `reader-cited` holds exactly the passage after it, the page scrolled, no notice; a missing passage sets the notice and draws nothing) and `TranslationScriptTests.testBilingualViewAndFormattedTranslationsAndBack` (runs read from the original nodes, bilingual span with link and `strong`, `javascript:` link dropped, block keeps its `lang`, switch to translation-only, Show Original restores the exact HTML). Headless `xcodebuild test` on the iPhone 17 simulator (iOS 27.2): 49 of 49 passed (before the last change, which only reworded the default language's menu label; the simulator build after it succeeded). Unsigned device and simulator builds with `-warn-long-function-bodies=100 -warn-long-expression-type-checking=100`: both succeeded; no changed file over the limit (`AskSourceRow`'s body was split after it measured 109–113 ms); the remaining warnings are `ReaderScreen.body` (145–190 ms, unchanged file) and `ShareSaveView`. `ci_post_clone.sh`: project matches the generator.
- **Simulator check (iPhone 17, iOS 27.2, `--preview-library`).** On the English synthetic article the menu shows Translation Options with Bilingual View and Translate Into; Translate Into lists Apple's languages with a check on "Default: English (United States)" (seen after rebuilding with the final wording); choosing Dutch was saved as `translationTarget = nl` (reset afterwards). No Translate item appeared for Dutch, because the simulator reports every pair unsupported. Bilingual View's subtitle isn't shown by the system menu.
- **Not verified.** Any real translation (simulator pairs are unsupported), so the bilingual view and kept formatting were only checked with injected translations; whether Apple's translation keeps `.link` and inline presentation intents on iOS 26.4+ is undocumented and unknown. Ask Your Library end to end (no on-device model in the simulator), so tapping a real citation, the 0.5 s sheet-to-reader hand-off, the blue highlight on screen, the notice's look, and VoiceOver announcements were not seen. The CI compile with Xcode 16.4; the gates are reasoned (`compiler(>=6.3)` for iOS 26.4 symbols, iOS 18 symbols behind `#available`). iOS 17.0–17.1 (no CSS highlights: the passage is scrolled to but not drawn) was reasoned, not run.

#### Review follow-up for cited passages and translation choices (8 December 2026, same branch)

- **Review of `4d181e0`: REQUEST CHANGES; fixed here.**
  - **Medium: a batch in the previous language could be merged and saved under the new one.** After Translate Into changed during a run (or after Stop, then a change), a returning batch was merged into `translations`/`formatted` because only the article URL was checked; the next Translate then showed those paragraphs under the new language and saved a mixed copy under the new pair. `prepare` now bumps a `languages` counter whenever it resets the translations, and a batch is merged only if the counter matches the one its run started with. The batch loop moved into `runBatches(translate:message:)` (Apple's session is passed in by `run(_:)`) so a test can stand in for the session.
  - **Low: with Spanish chosen, a Spanish article offered nothing.** `ArticleTranslation.offer(source:chosen:preferred:)` (replacing `targets`) uses the chosen language unless the text is already in it, then the iPhone's first language. The Reading Context sheet's offer uses the same rule.
  - **Wording.** The Translate Into picker is now under a menu section headed "For Translate, here and in Reading Context", so it isn't mistaken for the separate language setting for AI notes on `main`. Compiled; not looked at on screen.
- **Tested.** New `TranslationScriptTests.testABatchForThePreviousLanguageIsNeitherMergedNorSaved` (real `WKWebView`, real `LocalStore` with the article installed; the offer is set by the test because the simulator reports every pair unsupported): a French article, Translate into English, and while the batch is out the language changes to German; the English batch is not merged, the page shows the original, and nothing is saved for fr>en or fr>de; translating into German then keeps and saves only German. With the counter check removed, the same test fails (the English text is merged and reused, nothing German is saved), and passes with it. `ArticleTranslationTests`: the chosen language and its fallback (no choice; English article with German chosen; Spanish article with Spanish chosen offers the iPhone's English; French article offers Spanish; Spanish everywhere offers nothing; the same for notes). `swift test` in `ios/ReaderCore`: 245 tests, 0 failures. Headless `xcodebuild test` on the iPhone 17 simulator (iOS 27.2): 50 of 50 passed. Unsigned device and simulator builds with `-warn-long-function-bodies=100 -warn-long-expression-type-checking=100`: both succeeded; the only long-body warning is `ShareSaveView` (not touched). `ci_post_clone.sh`: project matches the generator.
- **Not verified.** As in the entry above; still no real translation on any device.

### Long articles read whole, configurable widgets and "Ready to read" notifications (8 December 2026, branch `feat/long-articles-widgets-ready`, not merged)

- **What changed (issue 92, rows 14, 20 and 24; device only, no backend change).**
  - **Long articles (14).** Reading Context reads every part of a long article instead of at most 8 evenly spaced parts. Part notes that don't fit the final call together are combined in rounds of consecutive notes (`LongArticleNotes`, ReaderCore) until they do; the sheet shows "Combining notes, N of M…". The final guided-generation call, its answer cap (`NoteSchema.maxAnswerTokens`) and keeping a cut-off stream's last partial note are unchanged. `excerpted` is now set only when something wasn't read (a part or group the guardrails declined, or material cut to fit); the sheet's line for it reads "Parts of this long article weren't read, so the note covers only the rest." Part and combining notes are saved as they arrive (`PartNoteCheckpoint`, new `LocalStore` table `part_notes`), so a run that iOS ends, rate limits or the reader cancels resumes from the next unread part; they are deleted when the note is saved, with the download, on a new content version and with the article. No part limit, budget or cap was added; `Plan.maxParts` was removed. The AI switch and the background rate-limit, heat and Low Power handling are unchanged.
  - **Configurable widgets (20).** Continue Reading and Up Next are `AppIntentConfiguration` widgets with one parameter: All Articles, Favourites, Unread, Under 10 min or a collection (`WidgetFilter` in ReaderCore; `ReadingWidgetConfiguration` and `WidgetListEntity` in the new `ReaderWidget/WidgetConfiguration.swift`, widget extension only, not discoverable). The App Group snapshot gains `collections` and `filtered` (additive; older snapshots decode with none), computed by the app with the Up Next ranking and the Library's filter rules, favourites from this device's stars. A filtered widget's heading names the filter ("Up Next · Favourites"), Next steps within it (one cursor per choice), and an empty choice says "No favourites to read" and the like. Widgets placed before this keep showing All.
  - **"Ready to read" (24).** Settings → Notifications → **Notify When Articles Are Ready**, off by default. Turning it on asks iOS for notification permission (alerts only); if refused, it turns back off and offers Open Notification Settings. When the last file of an unread Library article is installed while the app isn't active, a local notification "Ready to read" with the title is posted; several within 3 seconds or in one background download batch make one "N articles ready to read" summary that opens the Library. Tapping a single one opens the article. Logic in `ReadyNotices` (ReaderCore); `LocalStore.accept` now returns whether the file completed the download.
  - **Shared files, kept small.** `Views.swift`: one line (`ReadyNotificationSettings()` in Settings). `AppState.swift`: one line (`ReadyNotifications.register()` at launch). `Downloads.swift`: the completion hand-off and the batch flush before the background session's completion handler. `LocalAI.swift`: the checkpoint argument. `ReadingContextView.swift`: the combining step's text and the `excerpted` wording. `SystemIntegration.swift`: favourites and collection names for the snapshot, and clearing every widget cursor. `ReaderScreen.body` was not touched. Project regenerated with `/usr/bin/python3 scripts/generate-project.py` (two new app/widget files). **No Info.plist, entitlement, capability, App Group, extension, signing or version change.** Local notifications needed no entitlement or Info.plist key.
  - **Decisions made for the owner.** Ready notifications are announced only for unread, unarchived articles, use the default interruption level with no sound or badge, and are not shown while PageStash is on screen. A content-version update of an unread article would announce it again. The 3-second grouping window. Widget filter names reuse the Library chips' titles; "All Articles" is the default. Combining notes use the part note's 160-token cap and a 70-word limit, like part notes.
- **Tested (locally, macOS 27.2.1, Xcode 27.2, one build at a time).** `swift test` in `ios/ReaderCore`: 261 tests, 0 failures. New: every part of a ~6,000-sentence article read exactly once with long notes combined in rounds, every call within the 4,096-token window, progress never stepping back and `excerpted` false; short notes skipping combining; a run rate limited at part 4 resuming at part 4 from the checkpoint with the first three notes reused; groups always shrinking and keeping order; stable checkpoint keys; the `part_notes` table surviving reopening and cleared on note save, new version and deletion; `accept` reporting only the completing file; widget filters (favourites, unread by synced progress, under 10 minutes needing a length, a collection led by the article in progress, a removed collection showing no matches, Next within a filter, key round trips, older snapshots); ready notices (who is announced, one versus summary wording, duplicates). Updated: the CJK long-article test (notes now combined rather than each cut) and the very-long-article test (was "samples 8 and says so"). Unsigned `xcodebuild` builds for generic iOS device and the simulator: exit 0; with `-warn-long-function-bodies=100 -warn-long-expression-type-checking=100` no new or changed function was reported. `check-intent-metadata.py`: app 14 descriptions, 0 rejected; widget extension (new `ReadingWidgetConfiguration`, `WidgetListEntity`) 1 description, 0 rejected. Headless `xcodebuild test` on the iOS 27.2 iPhone 17e simulator: 46 of 46 passed. `ci_post_clone.sh`: project matches the generator.
- **Seen in the simulator (`--preview-library`, iPhone 17e, iOS 27.2, light).** Settings shows the Notifications section; turning the switch on raised the system permission alert, and Don't Allow turned it back off with the explanation and Open Notification Settings.
- **Not verified.** The Xcode 16.4 (CI) compile (not installed here; the APIs used are iOS 17 WidgetKit/App Intents and iOS 15–16 UserNotifications, no SDK gating needed). Anything from Apple's real model: no part, combining or final note was generated, so how well combined notes keep each part's points, and the time and rate limiting of a long article's many calls in the background, are unmeasured. The widget editor's list, a filtered widget on the Home or Lock Screen, and existing widgets carrying over to the configurable kind (only the snapshot logic is unit tested; no widget was placed). A notification actually delivered after a background download and a tap opening the article (needs a real background URL session on a device). VoiceOver and the largest text sizes for the new Settings section and widget headings. Physical device. The simulator's notification permission for the app was left denied by the check above.
- **Review follow-up (8 December 2026).** Independent review of `9a01ce9` approved with low findings, fixed on top:
  - Ready notifications for downloads that finish while the app runs in the background are no longer left to the 3-second timer alone: the app holds a UIKit background task from the first pending article until the notification is posted, and also posts what is pending before a background refresh completes and when the scene moves to the background.
  - Only articles saved within the last 24 hours are announced (`ReadyNotices.recentlySaved`), so an older unread article whose download only now had room, or was restored, doesn't produce a "Ready to read" notification, matching the Settings footer.
  - An empty answer from a combining call no longer fails the note after every part was read: like an empty part note, the group is left out and the note is marked `excerpted`.
  - "Combining notes, N of M" counts only groups that need a call (single notes passing through are not counted).
  - CI's App Intents description check also runs on the widget extension's metadata (`PlugIns/ReaderWidget.appex`), which now carries the configuration intent.
  - Tested: `swift test` 263 tests, 0 failures (new: an empty combined note marks the note instead of failing and the combining steps equal the real calls; announcements only for recently saved articles). Headless `xcodebuild test` on the iOS 27.2 iPhone 17e simulator: 46 of 46 passed. The background-task path was not run on a device.

### Release 0.7.3 (build floor 20) (8 December 2026)

- **Version.** `MARKETING_VERSION, BUILD` is `0.7.3`, `20`; the project was regenerated with `/usr/bin/python3 scripts/generate-project.py`. Tagging follows the owner's "u can just keep going" of 8 December 2026 (given after being told a tag needed a go-ahead), as for 0.7.2; the `v0.7.3` tag push is recorded separately.
- **What the app build carries** (all merged on 8 December 2026, entries above), from issue #92: library management and the AI Features switch with Note Language (#101, rows 13 and 17); opening cited passages from Ask Your Library and translation choices, plus the image-tap fix for highlights (#103, rows 15 and 16); every part of long articles read, configurable widgets and ready-to-read notifications (#104, rows 14, 20 and 24). Plus everything in 0.7.2.
- **Xcode Cloud.** `v0.7.2` produced build 19 (its archive check succeeded; its App Store Connect status was not observed), so Next Build Number should be 20 or higher; `ci_post_clone.sh` refuses the archive if it is lower. The result of the `v0.7.3` tag build is recorded after it finishes.
- **Permissions.** No Info.plist, entitlement or extension change since 0.7.2. Ready-to-read notifications ask for notification permission (alerts only) only when the owner turns them on in Settings.
- **Not verified before release.** None of these changes has run on a physical iPhone. Not seen anywhere: real on-device model output in a chosen Note Language or for combined long-article notes, a real translation (Translate Into, Bilingual View, kept formatting), Ask Your Library opening a cited passage end to end, a configured widget on a Home Screen, and a real background ready notification and its tap.

## Not yet tested

- On-device Reading Context against Apple's real on-device model: prompt fit, part sizes, parse success, output quality, guardrail refusals, injection resistance, latency per note and question answers. The development Mac reported `modelNotReady` throughout 12 November 2026.
- Apple's Private Cloud Compute for long articles: any successful call, output quality, latency, reasoning-token use, daily-limit and rate-limit fallback, and iOS behaviour without the entitlement. It needs the owner's entitlement and a physical iOS 27 device.
- Reading context against a real provider: answer quality, latency and cost per note, and the sheet in Dark and with VoiceOver.
- Installation from TestFlight on the iPhone (build 0.5.0 (13) is uploaded; build 0.4.4 (12) was Testing for the owner). Signed physical-device installation and launch have passed.
- Complete SwiftUI accessibility/layout coverage and physical-device rendering. Main simulator flows have passed interactive checks.
- Further physical-device coverage beyond the owner's successful article/image offline restart check.
- Naturally scheduled background refresh over multiple days, low-power restrictions, reboot/force-quit behavior and background transfer relaunch callbacks.
- Instrumented production MCP integration and production auth/storage failure recovery. The owner confirmed the production phone sign-in/save/download path.
- Northflank restart/crash recovery and provider access-log configuration. Render is an unprovisioned alternative.
- Real ChatGPT/Claude OAuth linking and token refresh.
- Existing Telegram assistant configuration and a real save request through that assistant.
- Backup restoration, large libraries, accessibility audit and provider account deletion failure recovery.

## Physical-device acceptance

1. Install a signed build and sign in to the deployed backend.
2. Save a public article with images. Wait for `Available offline`, not merely `Ready` on the server.
3. Close/relaunch the app in airplane mode. Read the complete text/images, search text, change reading position, archive/add a collection, and restart again.
4. Reconnect. Verify queued changes arrive once and do not regress on refresh.
5. Put the app in the background without swiping it away. Save a second article externally. Confirm a **naturally scheduled** run downloads it; record save/refresh/completion times. Repeat with Wi-Fi, cellular disabled, Low Power Mode and Background App Refresh disabled.
6. Interrupt an image transfer, restart the app, refresh and verify recovery. Test expired download capabilities and a changed content version.
   While transfers are pending, toggle cellular access on and off; confirm existing requests restart under the selected policy and verified files remain readable.
7. Remove a download and verify it stays removed during automatic sync. Explicit download must restore it.
8. Sign out while downloads are active; verify late callbacks cannot restore content. Sign in again and verify a fresh local library.
9. From each assistant host save an article and labelled brief, check status, retry identical submissions and revoke access. Verify library management fails using that agent credential.
10. In an isolated test account, verify deletion removes account data and referenced private files. Do not use your real library as disposable test data.

## Release gate

Do not describe the app as device-ready until signed installation, real offline reading, and natural background downloading have been observed. Do not describe ChatGPT or Claude as supported until their live checks pass. This is a personal beta; public release requires the operational/security work listed in `ARCHITECTURE.md`.
