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
- **Company suggestions** (opt-in per device, off by default): up to six web searches a week, or when you tap Suggest companies now. Your provider bills the searches, and they're recorded in Insights > AI spend.
- **Save**: a saved posting becomes a normal Saved application, so the usual job match scoring runs on it.

**Your data stays on the device.** Discovered postings are kept in a separate on-device store and never sync to iCloud. Your watchlist, your search profile, the feed toggles and the applications you save sync across devices; the Adzuna key and the background-check setting stay on each device.
