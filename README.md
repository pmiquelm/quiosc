# Quiosc

A personal newsstand (The Economist, The New Yorker, NYT, The Guardian, Ara) plus a shield on social apps you pick. One iPhone, installed through TestFlight, not for the App Store. The full spec is in [DESIGN.md](DESIGN.md).

**You don't need a Mac with Xcode.** Everything is built on GitHub's Macs by GitHub Actions: every pull request and every merge to `main` is compiled, tested, signed and sent to TestFlight. All you need is a web browser, this repo, a paid Apple Developer account and the iPhone.

## Status (2026-11-28)

The code compiles with Xcode 26.6 on GitHub Actions, and all 44 unit tests pass. Nothing has run on the phone yet.

| Part | Code written | Verified |
|---|---|---|
| PR 1: skeleton, App Group, `quiosc://today`, models, four tabs | yes | compiles; tests pass |
| PR 2: RSS parser, catalog, refresh, dedupe, prune, tests | yes | compiles; tests pass |
| PR 3: Guardian and NYT key adapters | yes | compiles; tests pass |
| PR 4: reading UI (native reader, in-app web view, Safari fallback) | yes, including top-stories web-archive prefetch | not yet built or seen on a screen |
| PR 5: authorization, picker, settings | yes | compiles; needs the phone |
| PR 6: Device Activity Monitor, debug shield | yes | compiles; needs the phone |
| PR 7: shield copy, handoff notification, pause | yes | compiles; needs the phone |
| PR 8 (first half): swipe right on a row to save/unsave | yes | not yet built |
| PR 8 (second half): resume mid-story (paragraph for typeset stories, scroll fraction for web pages) | yes | not yet built |
| Ad blocking in the in-app web view and prefetched copies | yes | not yet built |
| Settings tab: sections per paper, Today filters, muted words | yes | not yet built; most new section feeds not yet checked |
| Reader switch (prototype): one setting for the whole app, Reader view in place of the web page, better subheadings and captions | yes | not yet seen on a phone |
| Usage heads-up notifications at 25%, 50% and 75% of the daily budget (posted by the monitor) | yes | not yet seen on a phone |
| Usage tab: stories, words read, time, finished and abandoned, by day/month and by paper | yes | not yet seen on a phone |
| Search on Today; The Economist's World Ahead section | yes | not yet seen on a phone |
| Read time on rows (paper's own figure, else words at your speed), "x/y min" while under way, auto-save at 10% read | yes | not yet seen on a phone |
| Overnight background refresh and offline saving (PR 9), plugged in; "Last background update" in Settings | yes | not yet seen on a phone |
| Settings › Diagnostics: event log (refreshes, offline saving, saved copies, background runs) and app state, to copy and send | yes | not yet seen on a phone |
| Share to Quiosc: a "Quiosc" share-sheet extension keeps the whole page (pictures included) as it is shared, for offline; shared pages go to Saved and to Papers › Ad hoc | yes | not yet seen on a phone |
| PRs 8–10, rest | not started | — |

## How building works

There is one workflow, **Build** (`.github/workflows/build.yml`), under the repo's **Actions** tab. It runs on every push to a pull request, on every merge to `main`, and when you press **Run workflow**. It has two jobs:

| Job | What it does | Needs |
|---|---|---|
| **test** | Generates the Xcode project from `project.yml`, builds it for the iOS Simulator (unsigned), runs the tests | Nothing |
| **testflight** | Only if the tests pass: builds a release, signs it with your Apple account, uploads it to TestFlight and labels it (see [How changes ship](#how-changes-ship)) | The one-time setup below |

Both run on GitHub's `xcode-27` machines (macOS 27 with Xcode 27; App Store Connect requires the iOS 27 SDK from April 2027) and pick the newest Xcode there (the shield's "Read Quiosc" button needs the iOS 26.5 SDK or newer). There is no `.xcodeproj` in the repo: [XcodeGen](https://github.com/yonaskolb/XcodeGen) generates one from `project.yml` on each run. To add or remove a Swift file, add or remove it in the right folder; nothing else needs editing.

**Reading a failed build:** Actions → the red run → the red step shows the compiler errors. The full log is attached at the bottom of the run page as `test-logs` (or `testflight-logs`).

**Cost:** the repo is public, so GitHub's standard Mac runners are free and there's no monthly minute limit. (Larger runners are billed even on public repos; check Settings → Billing if a charge ever appears.) The test job takes about 2 minutes and the TestFlight job about 5.

## Getting it on your iPhone: one-time setup

Do these in order. Steps 1–2 involve waiting on Apple, so start them early.

### 1. Join the Apple Developer Program

Enroll at <https://developer.apple.com/programs/enroll/> with the same Apple ID your iPhone uses (99 €/year). A free account can't use Family Controls, which the shield needs. Enrollment can take a day or two to be approved.

### 2. Register the identifiers

At <https://developer.apple.com/account/resources/identifiers/list>:

1. **+ → App Groups →** description `Quiosc`, identifier `group.com.miquelmir.quiosc`.
2. **+ → App IDs → App**, four times, with these bundle IDs (Explicit). For each one, tick **App Groups** and **Family Controls (Development)** under Capabilities (not "Family Controls App and Website Usage": Quiosc doesn't read usage data), then after saving, open it, click **Configure** next to App Groups and tick `group.com.miquelmir.quiosc`:

   | Description | Bundle ID |
   |---|---|
   | Quiosc | `com.miquelmir.quiosc` |
   | Quiosc Monitor | `com.miquelmir.quiosc.monitor` |
   | Quiosc Shield Config | `com.miquelmir.quiosc.shield-config` |
   | Quiosc Shield Action | `com.miquelmir.quiosc.shield-action` |

   The share extension, `com.miquelmir.quiosc.share` ("Quiosc Share"), needs **App Groups** only, not Family Controls. The upload normally registers it on its own; if the TestFlight job fails naming it, add it here by hand like the others (App Groups ticked and configured, nothing else).

### 3. Ask Apple for the Family Controls distribution entitlement

Family Controls works in development builds without asking, but **TestFlight builds need Apple's approval.** Request it at <https://developer.apple.com/contact/request/family-controls-distribution>, once **for each of the four bundle IDs** above. Say it's a personal app that limits your own social media use. Approval can take days to weeks. Once approved, check each App ID: if a **Family Controls (Distribution)** capability has appeared, tick it on all four. You can do steps 4–6 meanwhile, but the TestFlight upload fails at signing until approval comes through.

### 4. Create the app in App Store Connect

At <https://appstoreconnect.apple.com/apps>: **+ → New App**, platform iOS, name anything not already taken on the App Store (e.g. "Quiosc Personal"), language English, bundle ID `com.miquelmir.quiosc`, SKU `quiosc`, access Full. Nothing gets published; the app record is just where TestFlight builds land.

### 5. Create an App Store Connect API key

This lets GitHub sign and upload on your behalf, so you never need Xcode or a certificate on a Mac.

App Store Connect → **Users and Access → Integrations → App Store Connect API → Team Keys → +**. Name it `GitHub Actions`, access **Admin** (needed to create signing certificates). Then:

- **Download the `.p8` file.** Apple only lets you do this once, so keep it somewhere safe.
- Note the **Key ID** (in the key's row) and the **Issuer ID** (above the table).

Also note your **Team ID**: <https://developer.apple.com/account> → Membership details, 10 characters.

### 6. Add the secrets to GitHub

In this repo: **Settings → Secrets and variables → Actions → New repository secret**, one per row:

| Secret | Value |
|---|---|
| `APPLE_TEAM_ID` | Team ID |
| `ASC_KEY_ID` | Key ID |
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_KEY_P8` | Open the `.p8` file in TextEdit and paste the whole thing, `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` lines included |
| `GUARDIAN_API_KEY` | Optional. A free key from <https://open-platform.theguardian.com/access/> gives Guardian full text in the reader |
| `NYT_API_KEY` | Optional. A key from <https://developer.nytimes.com> adds NYT Top Stories |

Without the two optional keys, those papers come from RSS only. The keys are written into the build on GitHub and never committed.

### 7. Run the Build workflow

Actions → **Build** → **Run workflow** (branch `main`) → Run. Wait for it to go green (about 5 minutes). Apple then processes the build for another 10–30 minutes and emails you when it's done.

### 8. Install on the phone

1. In App Store Connect → your app → **TestFlight → Internal Testing → +**, create a group (e.g. `Me`), add yourself, and add the build to it. Turn on **Automatic Distribution** for the group so later builds arrive on their own.
2. On the iPhone, install **TestFlight** from the App Store and sign in with the same Apple ID. Quiosc appears there; tap **Install**.

TestFlight builds expire after 90 days. Run the workflow on `main` again to get a fresh one.

### 9. First run on the phone

Use the reader for a few days before turning the shield on (see Rollout in DESIGN.md). Then test the shield: Limits → Allow Screen Time access → Choose apps → **Force shield now** → open a picked app. You should see "Time for the paper" and get the notification.

If Screen Time access stays "Not asked yet" after you tap Allow, the Family Controls entitlement is missing from the signed build (see step 3).

## How changes ship

Every change is tried on the phone before it reaches `main`.

1. **Work on a branch and open a pull request.** Nothing is pushed straight to `main`.
2. **Every push to the pull request is built, checked, and uploaded to TestFlight.** A newer push cancels the
   older run, so only the latest commit is uploaded. Documentation-only changes don't build.
3. **Try it on the phone.** In the TestFlight app, the build's *What to Test* says where it came from:
   `PR #12: <title>`, the branch and commit, and "Not on main yet". If something's wrong, push a fix to the same
   pull request and a new build follows.
4. **When it works, merge the pull request** (a merge commit, so commit ids stay valid). The merge builds and
   uploads once more, labelled `main`, so the phone ends up on `main` again.

Build numbers are the UTC time of the run, `YYMMDD.HHMM.SS` (e.g. `261129.1532.7`), so they always go up
whichever branch they come from. To change the version people see, edit `MARKETING_VERSION` in `Config/Shared.xcconfig` in a pull request.
TestFlight builds expire after 90 days; **Actions → Build → Run workflow** on `main` makes a fresh one.

**One-time settings** (only the repo owner can change them):
- App Store Connect → the app → TestFlight → your internal group → turn on **Automatic Distribution**, so every
  upload reaches the phone without adding it by hand.
- GitHub → Settings → Branches → **Add branch ruleset** for `main`: *Require a pull request before merging*
  (0 approvals) and *Require status checks to pass* (the `test` and `testflight` checks). Under Settings → General, tick
  **Automatically delete head branches**.

## When the TestFlight job fails

| Error in the log | Meaning | Fix |
|---|---|---|
| `Missing repository secrets: …` | Step 6 isn't finished | Add the secrets it names |
| Mentions `Family Controls` / `com.apple.developer.family-controls` and a provisioning profile | Apple hasn't approved distribution yet | Wait for step 3, then run again |
| `No suitable application records were found` | No app in App Store Connect | Step 4; the bundle ID must be exactly `com.miquelmir.quiosc` |
| `Authentication failed` / `401` | API key secrets are wrong | Check Key ID and Issuer ID; paste the whole `.p8` again |
| `90474` … `support iPad multitasking` | The build came out iPhone + iPad | Every target in `project.yml` must keep `TARGETED_DEVICE_FAMILY: "1"` |
| Anything about App Groups | Group not attached to all four App IDs | Step 2, the **Configure** part |
| `Your account has reached the maximum number of certificates` | Old workflows created a development certificate on every run | The workflow no longer does; revoke the old **Apple Development** certificates at developer.apple.com → Certificates if you want them gone |
| `… is missing the … entitlement` | The archive lost App Groups or Family Controls before signing | Check `CODE_SIGN_ENTITLEMENTS` in `project.yml` for that target |

## Where this departs from DESIGN.md (and why)

- **XcodeGen `project.yml` instead of an Xcode-created project**, so the project can be generated on GitHub's machines. It produces the same four targets with the plists and entitlements listed in the doc.
- **Built on GitHub Actions with Xcode 26.6+, not Xcode 16 on a local Mac**, because of the iOS 26.6 phone and the iOS 26.5 shield API.
- **TestFlight instead of installing from Xcode.** Without a local Mac, that's the only way onto the phone, and it requires Apple's Family Controls distribution approval.
- **`AppTab`, not `Tab`**, so it doesn't clash with SwiftUI's `Tab` type.
- **New Yorker hide list adds `Goings On`** (event listings), found in the 2026-11-02 re-fetch of `/feed/everything`.
- **Economist Briefing, Finance & economics, and Europe are enabled.** They passed the article-shape check on 2026-11-02.
- **Drafts older than 14 days are never inserted.** Economist section feeds carry 300 items, some from 2022.
- **`lastHandoffAt` is stamped when the notification is submitted, not when `add` succeeds**, so two shield callbacks in the same second can't both post.
- **`intervalDidStart` resets the pause and handoff counters only on a new day.** Changing a setting restarts monitoring, which also starts an interval, and that must not hand out fresh pauses.
- **The monitor posts notifications too.** At 25%, 50% and 75% of the daily budget it posts a heads-up (one per milestone per day; a toggle under Limits → Notifications turns them off). Each milestone is an extra `DeviceActivityEvent` on the same apps, so per-app mode has four events per app; if iOS rejects that many, monitoring starts without the milestones and the debug log says so. 100% is still the shield's "Today's papers are ready".
- **Guardian RSS standfirsts drop the trailing "Continue reading…".**
- **Two extra columns:** `Article.isHiddenByDefault` (the New Yorker toggle) and `FeedSource.chip` / `sortOrder`.

## Not done yet

- Prefetch does not yet detect a paywall interstitial (saved while logged out); a paper is prefetched only after the owner has opened one of its stories live (login and cookie banner answered), and archives are taken when leaving a page, not when it first loads. No "Not on this phone yet" offline row state.
- PRs 8–10: resuming mid-story, the overnight cache, three stories on the shield.
- A real app icon (`AppIcon.png` is a placeholder serif Q, there so App Store uploads validate).
