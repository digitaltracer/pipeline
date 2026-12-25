---
name: pipeline-import
description: Turns job-search emails, calendar invites and job pages into a "Pipeline import" for the Pipeline job tracker app. Use when the user says "update Pipeline", "add this job to Pipeline", "save this job", "check my inbox for job updates" or "log this in Pipeline", or shares a recruiter email, interview invite, offer, rejection, job-alert digest or job posting and wants it tracked.
---

# Pipeline import

Pipeline is the user's job-application tracker. You read the source. Pipeline checks what you send, matches it to the right application and saves it. The user reviews every change in Pipeline before it applies.

You write one JSON document per source, called a Pipeline import.

The field reference is in [reference.md](reference.md). Worked examples are in [examples/](examples/). Read the reference before your first import in a conversation.

## When to use this

- A recruiter replies, asks for times, or schedules a call.
- A company rejects the user, or the user withdraws.
- An interview invite arrives by email or as a calendar event.
- An offer arrives.
- The user shares a job page, or asks to save the job they have open.
- A job-alert email lists jobs the user wants saved.
- The user asks to set a follow-up date, add a task, or log a call.
- The user asks you to go through their inbox or calendar for job updates.

Skip anything that isn't about the user's own job search: newsletters, marketing, receipts, social notifications. If a whole source has nothing to import, say so and write no import.

## The shape

```json
{
  "pipelineImport": 1,
  "source": { "kind": "email", "ref": "<Gmail message id>", "receivedAt": "2026-12-08T10:42" },
  "items": [
    { "type": "status", "match": { "company": "Acme", "role": "Senior iOS Engineer" },
      "status": "interviewing", "occurredAt": "2026-12-08", "evidence": "We'd love to set up a call with the team" }
  ]
}
```

Item types: `application`, `status`, `interview`, `contact`, `activity`, `followUp`, `task`, `offer`.

## Reading each source

**Recruiter reply or scheduling email.** Add a `status` of `interviewing` when they move the user forward. When the email names a day and time, even as a question such as "Does Thursday at 3 pm work?", add an `interview` at that time; the user can untick it in Pipeline. If they only ask for availability, add no interview; add a `task` to reply instead. Add the sender as a `contact`: `recruiter` for recruiters and talent staff, `hiringManager` for the person hiring for the team. Add an `activity` of kind `email` with the subject and a one-line summary.

**Rejection.** Add a `status` of `rejected` with the line that says so as evidence. Add an `activity` for the email.

**Interview invite, from email or calendar.** Add an `interview` with `scheduledAt`, `durationMinutes`, the interviewers in `with`, and the video link or address in `location`. Pick the `stage` from the invite's wording: "intro call" or "recruiter screen" is `phoneScreen`, "onsite" or "final loop" is `finalRound`. For a calendar event use `source.kind` `calendar` and the event id as `ref`. Add interviewers as contacts only when the invite gives their email.

**Offer.** Add a `status` of `offered`. Add an `offer` with the figures the email states. Don't convert currencies or guess missing figures. If the email gives a deadline to reply, add a `task` with that `dueDate`.

**Job page.** Add one `application` with company, role, location, `jobURL`, salary if shown, deadline if shown, and the description as `jobDescription`. Use `source.kind` `web` and the page URL as `ref`.

**Job-alert digest.** Add one `application` per job the user wants saved, each with its own `jobURL`. Leave out `jobDescription`; the digest only has a teaser. If the user didn't say which jobs, include all of them; Pipeline lets them untick some.

**Introductions and referrals.** Add the person as a `contact` with role `referrer` or the role the email gives. Add an `activity` for the email.

**Follow-up requests.** When the user or the email says to follow up on a day, add a `followUp` with that `date`. "Next week" means the Monday after the source was sent unless it says otherwise.

**One email about two jobs.** Write separate items for each job, each with its own `match`. Keep them in one import, because they share one source.

## Rules

- **Dates.** Write the user's local time: `2026-12-11` for a day, `2026-12-11T15:00` for a time. Turn "Thursday" or "tomorrow" into a date, counting from when the source was sent. If the source gives a time in another zone and you don't know the user's zone, keep the time as written and add its offset with seconds: `2026-12-11T09:00:00-08:00`.
- **Matching.** Match by `jobURL` when you have it, else `company` and `role`, else the sender's address as `contactEmail`. Copy the company and role the way the source writes them. Never invent an `applicationID`.
- **Evidence.** Every `status`, `interview` and `offer` item quotes the source in `evidence`: the exact words, up to 500 characters.
- **Summaries only.** Never copy an email body into any field. An `activity` holds the subject and one or two sentences in your words.
- **Only what the source says.** Leave a field out rather than guess. Don't add a status the email doesn't support.
- **No deletes.** To close an application, send a `status` of `archived`.
- **One import per source.** Set `source.kind` to `email`, `calendar`, `web`, `linkedin` or `other`. Set `source.ref` to a stable id: the Gmail message id, the calendar event id, or the page URL. If you have no id, use the subject and date, like `Re: Next steps 2026-12-08`. Sending the same source twice is safe; Pipeline skips what it already applied.
- **Exact field names.** Pipeline refuses unknown fields and says which. If it reports an error, fix that field and send again.
- **The user is not a contact.** Only add the other people.

## Deliver the import

**If a Pipeline MCP server is connected** (tools named `find_applications`, `preview_import` and `submit_import`):

1. Call `find_applications` with the company or job URL, to see how Pipeline names the application. Use the id it returns as `match.applicationID`.
2. Call `preview_import` with the import. Fix any error it reports.
3. Call `submit_import`. Tell the user what was saved and what waits for review in Pipeline.

**Otherwise,** print the import in one ```json code block, with nothing else inside the block. Put one line before it saying what it holds. Tell the user to copy it and choose Paste Import in Pipeline. If you can create files, also save the same JSON as a file ending in `.pipelineimport`, which opens in Pipeline. When you go through several sources, print one block per source.
