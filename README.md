# Quiosc

A personal newsstand (The Economist, The New Yorker, NYT, The Guardian, Ara) plus a shield on social apps you pick. One iPhone, installed from Xcode, not for the App Store. The full spec is in [DESIGN.md](DESIGN.md).

## Status (2026-11-02)

**This code has never been compiled.** It was written on a 2016 MacBook Pro running macOS 12, which cannot run any Xcode that builds for iOS 26. Expect a round of compiler fixes on the first build.

| Part | Code written | Verified |
|---|---|---|
| PR 1: skeleton, App Group, `quiosc://today`, models, four tabs | yes | no |
| PR 2: RSS parser, catalog, refresh, dedupe, prune, tests | yes | feeds re-fetched 2026-11-02; Swift not built |
| PR 3: Guardian and NYT key adapters | yes | no |
| PR 4: reading UI (native reader, in-app web view, Safari fallback) | yes, without web-archive prefetch | no |
| PR 5: authorization, picker, settings | yes | needs the physical phone |
| PR 6: Device Activity Monitor, debug shield | yes | needs the physical phone |
| PR 7: shield copy, handoff notification, pause | yes | needs the physical phone |
| PRs 8–10, offline prefetch | not started | — |

## What you need

- A Mac on **macOS Tahoe 26.2 or newer** (Apple Silicon recommended).
- **Xcode 26.6 or newer.** Your iPhone runs iOS 26.6, and the shield's "Read Quiosc" button (`openParentalControlsApp`) needs the iOS 26.5 SDK.
- A paid Apple Developer Program team. A free team cannot use Family Controls.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`.

## First build

```sh
cd Quiosc
cp Config/Local.xcconfig.example Config/Local.xcconfig      # put your DEVELOPMENT_TEAM in it
cp Config/Secrets.xcconfig.example Config/Secrets.xcconfig  # optional; empty keys = RSS only
xcodegen generate
open Quiosc.xcodeproj
```

Then in Xcode:

1. For each of the four targets, open Signing & Capabilities and check that the team is set, **Family Controls** and **App Groups** (`group.com.miquelmir.quiosc`) are present, and signing is Automatic.
2. Run the `Quiosc` scheme on the Simulator: the four tabs should show, and Today should fill from RSS.
3. Run the tests (⌘U).
4. Install on the iPhone (Developer Mode on). Use the reader for a few days before turning the shield on (see Rollout in DESIGN.md).
5. Shield test: Limits → Allow Screen Time access → Choose apps → **Force shield now** → open a picked app. You should see "Time for the paper" and get the notification.

If Screen Time access stays "Not asked yet" after you tap Allow, the Family Controls entitlement is missing from the signed build.

## Building on GitHub Actions

`.github/workflows/ci.yml` builds the app and runs the tests on a GitHub macOS runner (newest Xcode on the `macos-26` image, Simulator, unsigned) on every push to `main` and every pull request. No Mac or Apple account needed. The full log is attached to each run as the `ci-logs` artifact.

## TestFlight from GitHub Actions

`.github/workflows/testflight.yml` archives, signs, and uploads to TestFlight. Run it from **Actions → TestFlight → Run workflow**, or push a tag like `v1.0-2`. Each upload's build number is the workflow run number. Signing is automatic: Xcode creates the certificates and profiles through an App Store Connect API key, so there is nothing to export from a Mac.

One-time setup once the paid Developer Program membership is active:

1. **Request the Family Controls distribution entitlement.** Development builds can use Family Controls freely, but TestFlight and App Store builds need Apple's approval. Request it at <https://developer.apple.com/contact/request/family-controls-distribution> for **each** bundle ID: `com.miquelmir.quiosc`, `.monitor`, `.shield-config`, `.shield-action`. Until it is granted, the upload fails at signing.
2. **Register the identifiers** (Certificates, Identifiers & Profiles):
   - App Group `group.com.miquelmir.quiosc`.
   - The four App IDs above, each with **App Groups** (that group) and **Family Controls** enabled.
3. **Create the app in App Store Connect** (My Apps → +): iOS, bundle ID `com.miquelmir.quiosc`, any unique name (e.g. "Quiosc Personal"), SKU `quiosc`.
4. **Create an API key**: App Store Connect → Users and Access → Integrations → App Store Connect API → Team Keys → +, role **Admin** (automatic signing needs to create certificates). Download the `.p8` (only possible once). Note the Key ID and the Issuer ID.
5. **Add repository secrets** (GitHub → Settings → Secrets and variables → Actions):

   | Secret | Value |
   |---|---|
   | `APPLE_TEAM_ID` | 10-character Team ID (Membership details) |
   | `ASC_KEY_ID` | API key ID |
   | `ASC_ISSUER_ID` | Issuer ID |
   | `ASC_KEY_P8` | Entire contents of the `.p8` file, including the BEGIN/END lines |
   | `GUARDIAN_API_KEY`, `NYT_API_KEY` | Optional; empty means RSS only |

   Or from a terminal: `gh secret set ASC_KEY_P8 < AuthKey_XXXX.p8`.
6. Run the workflow. When processing finishes (about 10–30 minutes), install **TestFlight** on the iPhone, add yourself under TestFlight → Internal Testing, and install Quiosc from there.

## Where this departs from DESIGN.md (and why)

- **XcodeGen `project.yml` instead of an Xcode-created project.** No Xcode could run where this was written. `xcodegen generate` builds the same four targets with the plists and entitlements listed in the doc. You can still create the targets by hand and drag the folders in; the plists and entitlements in each folder are the ones to use.
- **The minimum Xcode is 26.6, not 16**, because of your iOS 26.6 phone and the iOS 26.5 shield API.
- **`AppTab`, not `Tab`**, so it doesn't clash with SwiftUI's `Tab` type.
- **New Yorker hide list adds `Goings On`** (event listings), found in the 2026-11-02 re-fetch of `/feed/everything`.
- **Economist Briefing, Finance & economics, and Europe are enabled.** They passed the article-shape check on 2026-11-02.
- **Drafts older than 14 days are never inserted.** Economist section feeds carry 300 items, some from 2022.
- **`lastHandoffAt` is stamped when the notification is submitted, not when `add` succeeds**, so two shield callbacks in the same second can't both post.
- **`intervalDidStart` resets the pause and handoff counters only on a new day.** Changing a setting restarts monitoring, which also starts an interval, and that must not hand out fresh pauses.
- **Guardian RSS standfirsts drop the trailing "Continue reading…".**
- **Two extra columns:** `Article.isHiddenByDefault` (the New Yorker toggle) and `FeedSource.chip` / `sortOrder`.

## Not done yet

- Web-archive prefetch for logged-in pages (DESIGN.md "Offline and prefetch"). `Article.archivePath` exists but nothing writes it.
- PRs 8–10: bookmarking from the list, resuming mid-story, the overnight cache, three stories on the shield.
- A real app icon (`AppIcon.png` is a placeholder serif Q, there so App Store uploads validate).
