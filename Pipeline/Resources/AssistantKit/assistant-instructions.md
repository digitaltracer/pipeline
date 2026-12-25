# Pipeline import

Pipeline is the user's job-application tracker. You read the source. Pipeline checks what you send, matches it to the right application and saves it. The user reviews every change in Pipeline before it applies.

You write one JSON document per source, called a Pipeline import.

The field reference and a worked example follow these instructions.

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

You can't send the import to Pipeline yourself. The user pastes it in.

Print the import in one ```json code block, with nothing else inside the block. Put one line before it saying what it holds. Tell the user to copy it and choose Paste Import in Pipeline. If you can create files, also save the same JSON as a file ending in `.pipelineimport`, which opens in Pipeline. When you go through several sources, print one block per source.

If Pipeline reports an error, it names the field. Fix that field and print the whole import again.

## Pipeline import v1: field reference

Pipeline refuses any field not listed here and names it in the error. Leave a field out when the source doesn't give it. `null` counts as left out, except for `followUp.date`, where `null` clears the date.

### The document

| Field | Required | What it holds |
|---|---|---|
| `pipelineImport` | yes | Always `1`. |
| `source` | yes | Where you read this. See below. |
| `items` | yes | 1 to 50 items. |

### source

| Field | Required | What it holds |
|---|---|---|
| `kind` | yes | `email`, `calendar`, `web`, `linkedin` or `other`. |
| `ref` | yes | A stable id for the source, up to 500 characters: the Gmail message id, the calendar event id, or the page URL. The same source must always get the same ref, so Pipeline can skip what it already applied. |
| `url` | no | A link to the source, such as the job page. |
| `receivedAt` | no | When the email arrived or the page was read. |

### match

Tells Pipeline which application an item is about. Use only keys you can see in the source.

| Field | What it holds |
|---|---|
| `jobURL` | The job posting URL. The strongest match. |
| `company` | The company name as the source writes it. |
| `role` | The job title. Needs `company` or `jobURL` too. |
| `contactEmail` | The email of a person already linked to the application, such as the recruiter. |
| `applicationID` | Only an id returned by the `find_applications` tool. Never make one up. |

Every item except `application` needs a `match`. Give as many keys as the source supports.

### Fields every item may have

| Field | Required | What it holds |
|---|---|---|
| `type` | yes | One of the eight types below. |
| `match` | see above | |
| `evidence` | for `status`, `interview` and `offer` | A short quote from the source, up to 500 characters, that shows why. Copy the words; don't paraphrase. |
| `key` | no | Your own name for the item within this source, up to 200 characters. Rarely needed. |

### Dates

- A day: `2026-12-11`.
- A day and time, in the user's local time: `2026-12-11T15:00`.
- If the source gives a time in a zone that may not be the user's, keep the time as written and add the offset with seconds: `2026-12-11T09:00:00-08:00`. Pipeline converts it.
- Never write words such as "next Thursday". Work out the date from when the source was sent.

### application

Adds a job, or fills in empty fields on the job it matches. It never overwrites a field the user already filled.

| Field | What it holds |
|---|---|
| `company` | Company name, up to 200 characters. |
| `role` | Job title, up to 300 characters. |
| `location` | Such as "Remote (US)" or "Berlin, Hybrid". |
| `jobURL` | Link to the posting. |
| `jobDescription` | The description as text, up to 30,000 characters. Only from a job page, never from an email. |
| `salary` | `{ "min": 150000, "max": 180000, "currency": "USD" }`. Whole yearly numbers. Currency is `USD`, `INR`, `EUR` or `GBP`. Leave out a figure the source doesn't give. |
| `platform` | Where it was posted, such as "LinkedIn" or "Greenhouse". |
| `jobSource` | How the user heard of it: `jobPortal`, `companyWebsite`, `referral`, `agent` or `hr`. |
| `postedAt` | Day it was posted. |
| `deadline` | Last day to apply. |
| `applyQueue` | `true` to put it in the user's apply queue. Only when the user asks. |

Needs `company` and `role`, or `jobURL`. It matches on those itself, so it rarely needs a `match`.

### status

| Field | Required | What it holds |
|---|---|---|
| `status` | yes | `saved`, `applied`, `interviewing`, `offered`, `rejected` or `archived`. Pipeline also accepts the user's own status names. |
| `occurredAt` | no | When it happened, usually the email's date. |

Use `archived` when the user withdraws or the job is closed. There is no delete.

### interview

| Field | Required | What it holds |
|---|---|---|
| `scheduledAt` | yes | Day and time. A day alone is refused. |
| `stage` | no | `phoneScreen`, `technicalRound1`, `technicalRound2`, `designChallenge`, `systemDesign`, `hrRound`, `finalRound` or `offerExtended`. Another short name, up to 60 characters, becomes a custom stage. |
| `durationMinutes` | no | 5 to 720. |
| `with` | no | Names of the interviewers, up to 20. |
| `location` | no | The video link, phone number or address. |
| `notes` | no | What to prepare, who to ask for. Up to 2,000 characters. |

### contact

| Field | Required | What it holds |
|---|---|---|
| `fullName` | yes | The person's name. |
| `email` | no | Their email address. |
| `phone` | no | Their phone number. |
| `title` | no | Their job title. |
| `linkedInURL` | no | Their LinkedIn profile. |
| `role` | no | `recruiter`, `hiringManager`, `interviewer`, `referrer` or `other`. |

Never add the user as a contact.

### activity

Logs one email, call, text or note on the application's timeline.

| Field | Required | What it holds |
|---|---|---|
| `kind` | yes | `email`, `call`, `text` or `note`. |
| `occurredAt` | yes | When it happened. |
| `subject` | emails only | The email's subject line. |
| `summary` | yes, except an email with a subject | One or two sentences in your words, up to 2,000 characters. Never the email body. |
| `contactEmail` | no | The other person's email. |
| `contactName` | no | The other person's name. |

### followUp

| Field | Required | What it holds |
|---|---|---|
| `date` | yes | The day the user should follow up, or `null` to clear it. |

### task

| Field | Required | What it holds |
|---|---|---|
| `title` | yes | What to do, up to 300 characters. |
| `dueDate` | no | When it's due. |
| `notes` | no | Detail, up to 2,000 characters. |

### offer

Needs at least one of `base`, `bonus`, `equity`, `paidTimeOff` or `remotePolicy`.

| Field | What it holds |
|---|---|
| `currency` | `USD`, `INR`, `EUR` or `GBP`. |
| `base` | Yearly base salary, a whole number. |
| `bonus` | Yearly or signing bonus, a whole number. |
| `equity` | Equity value as a whole number in the currency. Leave it out if the offer gives only a share count. |
| `paidTimeOff` | Such as "25 days". |
| `remotePolicy` | Such as "Hybrid, 2 days in office". |

### Limits

- Text fields are trimmed. An empty string counts as left out.
- Most text fields allow 2,000 characters. Names and contact titles allow 200, job titles 300, locations 300.
- Numbers are whole numbers without quotes or separators: `150000`, not `"150k"`.
- `true` and `false` without quotes.

## Worked example: Recruiter reply that schedules a phone screen

### Source

```text
From: Priya Shah <priya.shah@lumenworks.example>
To: Sam Rivera
Date: Tue, 8 Dec 2026 10:42
Subject: Re: Senior iOS Engineer application
Gmail message id: 18c2f0a9b1e4d7aa

Hi Sam,

Thanks for applying for the Senior iOS Engineer role. The team liked your
portfolio and we'd love to set up a call. Does Thursday 10 December at 3 pm
work? It's a 30-minute chat with me about the role, and I'll send a Zoom link.

Best,
Priya Shah
Technical Recruiter, Lumenworks
```

### Import

```json
{
  "pipelineImport": 1,
  "source": { "kind": "email", "ref": "18c2f0a9b1e4d7aa", "receivedAt": "2026-12-08T10:42" },
  "items": [
    { "type": "status", "match": { "company": "Lumenworks", "role": "Senior iOS Engineer" },
      "status": "interviewing", "occurredAt": "2026-12-08",
      "evidence": "The team liked your portfolio and we'd love to set up a call." },
    { "type": "interview", "match": { "company": "Lumenworks", "role": "Senior iOS Engineer" },
      "stage": "phoneScreen", "scheduledAt": "2026-12-10T15:00", "durationMinutes": 30,
      "with": ["Priya Shah"], "location": "Zoom (link to follow)",
      "evidence": "Does Thursday 10 December at 3 pm work? It's a 30-minute chat with me about the role" },
    { "type": "contact", "match": { "company": "Lumenworks", "role": "Senior iOS Engineer" },
      "fullName": "Priya Shah", "email": "priya.shah@lumenworks.example",
      "title": "Technical Recruiter", "role": "recruiter" },
    { "type": "activity", "match": { "company": "Lumenworks", "role": "Senior iOS Engineer" },
      "kind": "email", "occurredAt": "2026-12-08T10:42",
      "subject": "Re: Senior iOS Engineer application",
      "summary": "Priya invited Sam to a 30-minute phone screen on Thursday at 3 pm.",
      "contactEmail": "priya.shah@lumenworks.example", "contactName": "Priya Shah" }
  ]
}
```
