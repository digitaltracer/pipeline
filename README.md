# pipeline
An App to track your job applications

## Discover

Discover is an inbox of new postings from companies you watch. It reads their public job boards on **Greenhouse**, **Lever**, **Ashby**, **Workable** and **SmartRecruiters**, using the boards' own read-only APIs. You can also turn on job feeds and send job-alert emails to it.

**What it doesn't do**
- It doesn't scrape LinkedIn, Indeed, Naukri or any other logged-in site, and it never opens the links in your alert emails.
- It doesn't apply for you.
- There is no backend: everything runs in the app on your device.

**Adding companies** (from the Watchlist button in Discover)
- **Paste a link:** paste a careers page or posting link from `boards.greenhouse.io`, `job-boards.greenhouse.io`, `jobs.lever.co`, `jobs.ashbyhq.com`, `apply.workable.com`, `jobs.smartrecruiters.com` or `careers.smartrecruiters.com`. For a careers page that embeds Greenhouse (a `gh_jid` link), enter the Greenhouse board name.
- **From your tracker:** pick a board Pipeline found in your existing applications, including browser captures.
- **Suggestions:** approve a company suggestion. Suggestions only find Greenhouse, Lever and Ashby boards.

Every board is checked before it's watched: you see its open-posting count and sample titles and confirm the company name. Lever and Ashby don't report a company name, so check the sample titles for those. SmartRecruiters shows an unknown company ID as an empty board, so check the ID against the company's careers page if it has no postings.

SmartRecruiters needs one extra request per posting for its description, so Pipeline fetches at most 50 per company each check. A large company's postings fill in over several checks.

**Job feeds** (Settings > Search profile, under Where to look, each off by default). Every feed needs at least one target title in your profile, and shows where each posting came from.
- **Remotive:** remote jobs searched by your first target title, checked at most every 6 hours. Remotive publishes jobs 24 hours late, and its terms require naming Remotive and linking to the posting on remotive.com, which each row does.
- **Remote OK:** remote jobs filtered by your target titles, checked at most every 6 hours. Its terms require naming Remote OK and linking back to the posting on remoteok.com, which each row does.
- **Hacker News "Who is hiring?":** this month's thread, read once a day through the public Algolia HN API. Each top-level comment becomes a posting linked to the comment. Comments whose first line has no `|` are skipped.
- **Adzuna:** a job search covering India, the US, the UK and more, using your own free key from [developer.adzuna.com](https://developer.adzuna.com/signup). The key is stored only in this device's Keychain and never syncs. Adzuna's free access is for personal use; other uses need Adzuna's permission. Each check makes at most 6 calls (your first three target titles in your first preferred location), Adzuna postings are labelled "Jobs by Adzuna", their descriptions are short excerpts, and Adzuna's estimated salaries aren't shown.

**Job alerts.** Open a LinkedIn, Naukri or Indeed job-alert email in Gmail, click the Pipeline extension (Chrome or Safari) and choose **Send to Pipeline Discover**. The extension reads the jobs listed in the email and hands them to the app, which adds them to Discover the next time it opens or checks. Pipeline never fetches the alert links. To save one, choose **Open posting**, capture the page with the extension as usual, and the alert row disappears once it's saved. Alert postings close 21 days after they arrive.

**Background checks (Mac only, opt-in).** Turn on **Check for new jobs in the background** in Settings > Search profile, under Background checks. macOS then asks you to allow Pipeline in **System Settings > General > Login Items**; the Settings row shows when approval is waiting, with a button that opens that pane. Once allowed, a background check runs about every 12 hours while you're logged in, even when Pipeline is closed. It covers watched boards, Remotive, Remote OK, Hacker News and waiting alert emails; it never runs Adzuna (which needs the Keychain key) or anything that uses AI. It works only in a signed copy of Pipeline, and the app and the background check never run at the same time.

**Filtering is free.** Postings are filtered and ranked on your device against your search profile in Settings > Search profile (titles, skills, seniority, work authorization, sponsorship and posting age). No AI tokens are spent on discovered postings. The same job from a company board and a feed appears once, as the board posting.

**What spends AI**, always with your own provider key:
- **Draft from resume** (optional, only when you tap it): one call that fills the profile's titles and skills from your master resume. You review it before it's applied, and it never changes work authorization or sponsorship.
- **Company suggestions** (opt-in per device, off by default): up to six web searches a week, or when you tap Suggest companies now. Your provider bills the searches, and they're recorded in Settings > AI providers > AI spend.
- **Save**: a saved posting becomes a normal Saved application, so the usual job match scoring runs on it.

**Your data stays on the device.** Discovered postings are kept in a separate on-device store and never sync to iCloud. Your watchlist, your search profile, the feed toggles and the applications you save sync across devices; the Adzuna key and the background-check setting stay on each device.

## Use Pipeline with Claude and other assistants

Claude, Gemini and ChatGPT can already read your email, calendar and the page you have open. Pipeline lets them do that reading and send it the result: a job to save, a status change, an interview, a recruiter, a note, a follow-up date, a task or offer details. Pipeline matches each item to the right application and saves it through the same rules as a change you make by hand, so the timeline, checklist and reminders stay right. Entries added this way say "Via assistant" on the timeline.

**On a Mac, with Claude Desktop, Claude Code, Codex or Gemini CLI**
1. Turn on **Connect to Claude** in Settings › Claude. It is off until you do.
2. Add Pipeline to your assistant from the same pane. **Add to Claude Desktop…** asks you once for Claude's settings folder (`~/Library/Application Support/Claude`), adds Pipeline to its config and keeps a copy of the old file. The **Copy for …** buttons give you the entry or command for Claude Desktop, Claude Code, Codex and Gemini CLI. Restart Claude Desktop after adding it.
3. Ask, for example: "Go through my Gmail from this week and update Pipeline", or "Add the job I have open."

The assistant can look up your applications and contacts and send changes. New jobs, contacts, notes, tasks and follow-up dates are saved at once. Status changes, interviews, offers and anything Pipeline can't match wait on a review screen in Pipeline for you to apply. If Pipeline is closed, it opens in the background. While Pipeline is locked, the assistant can't read or change anything. Only apps running as you on this Mac can connect.

**Everywhere else (claude.ai, the Claude, Gemini and ChatGPT apps, iPhone)**
- **Claude:** export the Skill from Settings › Claude (**Export Claude Skill…**) and upload it to Claude. It teaches Claude the Pipeline import format.
- **Gemini or ChatGPT:** **Copy instructions for Gemini or ChatGPT** and paste them into a Gem or a ChatGPT project.

The assistant then writes a Pipeline import. Copy it and use **Paste import** in Pipeline, or open a `.pipelineimport` file it saved. Pipeline always shows what it is about to change before anything is saved.

**What it doesn't do:** it never deletes anything (archiving is a status change), it doesn't store email bodies (only a subject and the assistant's summary), and running the same import twice changes nothing the second time. The last 50 changes from imports are listed in Settings › Claude, each opening its application.

## Releasing

Follow these in order. The version is set once, in `scripts/release-macos.sh`, and both apps use it.

### 1. Update the iCloud database (only if synced data changed)

Do this when a type was added to `modelTypes` in `SharedContainer.swift`, or a stored property was added to one of those types. If you aren't sure, do it: running it again is harmless.

Released apps use Apple's **production** database, and it only knows what you deploy to it. If you skip this, the new data doesn't sync and may hold up other changes. Settings › Privacy and sync then says "Not syncing".

1. Build the debug Mac app and check the models. This sends nothing:

   ```bash
   xcodebuild -project Pipeline/Pipeline.xcodeproj -scheme Pipeline -destination 'platform=macOS' -derivedDataPath build/debug build
   build/debug/Build/Products/Debug/Pipeline.app/Contents/MacOS/Pipeline -prepareCloudSchema check
   ```

2. Add every type and field to the **development** database. Don't rely on using the app to fill it in: that only adds what you happened to save. If many types are new, the first run can fail with "the requests timed out" while Apple is still creating them; wait a minute and run it again.

   ```bash
   build/debug/Build/Products/Debug/Pipeline.app/Contents/MacOS/Pipeline -prepareCloudSchema upload
   ```

3. In the [CloudKit Console](https://icloud.developer.apple.com/dashboard), open `iCloud.com.pipeline.app`, choose **Development**, then **Deploy Schema Changes…**. Read the list, then deploy. **This can't be undone.** From then on, synced types and fields can be added, but not renamed, removed or given a different type.

### 2. Set the version

Change `RELEASE_MARKETING_VERSION` in `scripts/release-macos.sh` and commit it. Build numbers come from the date and time, so they never need changing.

### 3. Mac

```bash
scripts/release-macos.sh --format pkg
```

This signs the app, has Apple notarize it and puts the installer in `dist/`. The certificate and notary names come from a local settings file that stays out of git; `scripts/release-macos.sh --help` lists them. Open the `.pkg` to install it.

### 4. iPhone

```bash
VERSION=$(sed -n 's/^RELEASE_MARKETING_VERSION="\(.*\)"/\1/p' scripts/release-macos.sh)
xcodebuild archive -project Pipeline/Pipeline.xcodeproj -scheme Pipeline -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/Pipeline-iOS.xcarchive -allowProvisioningUpdates \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$(date +%y%m%d%H%M)"
xcodebuild -exportArchive -archivePath build/Pipeline-iOS.xcarchive -exportPath build/Pipeline-iOS \
  -exportOptionsPlist packaging/ios/ExportOptions.plist -allowProvisioningUpdates
```

The second `xcodebuild` uploads to App Store Connect with the Apple account signed in to Xcode. Apple takes a few minutes to process the build. Then open **TestFlight** in [App Store Connect](https://appstoreconnect.apple.com/apps) and add it to the **Just me** group, which doesn't pick up new builds by itself.

### 5. Check it

Install both, change something on one device and see it arrive on the other. Settings › Privacy and sync should say "Synced" on each, not "Not syncing".

### Apple's encryption question

App Store Connect asks what encryption an app uses, unless the app answers for itself. `ITSAppUsesNonExemptEncryption` is set to `NO` in `Pipeline/Info.plist` for that. It is a legal statement, and it holds while Pipeline only uses Apple's own encryption: HTTPS, the Keychain and SHA-256 fingerprints. Look at it again before adding any other encryption, or a library that brings its own. See [Apple's rules](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations).
