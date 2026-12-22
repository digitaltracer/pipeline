# Pipeline import v1: field reference

Pipeline refuses any field not listed here and names it in the error. Leave a field out when the source doesn't give it. `null` counts as left out, except for `followUp.date`, where `null` clears the date.

The JSON schema in `pipeline-import.schema.json` says the same thing in machine form.

## The document

| Field | Required | What it holds |
|---|---|---|
| `pipelineImport` | yes | Always `1`. |
| `source` | yes | Where you read this. See below. |
| `items` | yes | 1 to 50 items. |

## source

| Field | Required | What it holds |
|---|---|---|
| `kind` | yes | `email`, `calendar`, `web`, `linkedin` or `other`. |
| `ref` | yes | A stable id for the source, up to 500 characters: the Gmail message id, the calendar event id, or the page URL. The same source must always get the same ref, so Pipeline can skip what it already applied. |
| `url` | no | A link to the source, such as the job page. |
| `receivedAt` | no | When the email arrived or the page was read. |

## match

Tells Pipeline which application an item is about. Use only keys you can see in the source.

| Field | What it holds |
|---|---|
| `jobURL` | The job posting URL. The strongest match. |
| `company` | The company name as the source writes it. |
| `role` | The job title. Needs `company` or `jobURL` too. |
| `contactEmail` | The email of a person already linked to the application, such as the recruiter. |
| `applicationID` | Only an id returned by the `find_applications` tool. Never make one up. |

Every item except `application` needs a `match`. Give as many keys as the source supports.

## Fields every item may have

| Field | Required | What it holds |
|---|---|---|
| `type` | yes | One of the eight types below. |
| `match` | see above | |
| `evidence` | for `status`, `interview` and `offer` | A short quote from the source, up to 500 characters, that shows why. Copy the words; don't paraphrase. |
| `key` | no | Your own name for the item within this source, up to 200 characters. Rarely needed. |

## Dates

- A day: `2026-12-11`.
- A day and time, in the user's local time: `2026-12-11T15:00`.
- If the source gives a time in a zone that may not be the user's, keep the time as written and add the offset with seconds: `2026-12-11T09:00:00-08:00`. Pipeline converts it.
- Never write words such as "next Thursday". Work out the date from when the source was sent.

## application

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

## status

| Field | Required | What it holds |
|---|---|---|
| `status` | yes | `saved`, `applied`, `interviewing`, `offered`, `rejected` or `archived`. Pipeline also accepts the user's own status names. |
| `occurredAt` | no | When it happened, usually the email's date. |

Use `archived` when the user withdraws or the job is closed. There is no delete.

## interview

| Field | Required | What it holds |
|---|---|---|
| `scheduledAt` | yes | Day and time. A day alone is refused. |
| `stage` | no | `phoneScreen`, `technicalRound1`, `technicalRound2`, `designChallenge`, `systemDesign`, `hrRound`, `finalRound` or `offerExtended`. Another short name, up to 60 characters, becomes a custom stage. |
| `durationMinutes` | no | 5 to 720. |
| `with` | no | Names of the interviewers, up to 20. |
| `location` | no | The video link, phone number or address. |
| `notes` | no | What to prepare, who to ask for. Up to 2,000 characters. |

## contact

| Field | Required | What it holds |
|---|---|---|
| `fullName` | yes | The person's name. |
| `email` | no | Their email address. |
| `phone` | no | Their phone number. |
| `title` | no | Their job title. |
| `linkedInURL` | no | Their LinkedIn profile. |
| `role` | no | `recruiter`, `hiringManager`, `interviewer`, `referrer` or `other`. |

Never add the user as a contact.

## activity

Logs one email, call, text or note on the application's timeline.

| Field | Required | What it holds |
|---|---|---|
| `kind` | yes | `email`, `call`, `text` or `note`. |
| `occurredAt` | yes | When it happened. |
| `subject` | emails only | The email's subject line. |
| `summary` | yes, except an email with a subject | One or two sentences in your words, up to 2,000 characters. Never the email body. |
| `contactEmail` | no | The other person's email. |
| `contactName` | no | The other person's name. |

## followUp

| Field | Required | What it holds |
|---|---|---|
| `date` | yes | The day the user should follow up, or `null` to clear it. |

## task

| Field | Required | What it holds |
|---|---|---|
| `title` | yes | What to do, up to 300 characters. |
| `dueDate` | no | When it's due. |
| `notes` | no | Detail, up to 2,000 characters. |

## offer

Needs at least one of `base`, `bonus`, `equity`, `paidTimeOff` or `remotePolicy`.

| Field | What it holds |
|---|---|
| `currency` | `USD`, `INR`, `EUR` or `GBP`. |
| `base` | Yearly base salary, a whole number. |
| `bonus` | Yearly or signing bonus, a whole number. |
| `equity` | Equity value as a whole number in the currency. Leave it out if the offer gives only a share count. |
| `paidTimeOff` | Such as "25 days". |
| `remotePolicy` | Such as "Hybrid, 2 days in office". |

## Limits

- Text fields are trimmed. An empty string counts as left out.
- Most text fields allow 2,000 characters. Names and contact titles allow 200, job titles 300, locations 300.
- Numbers are whole numbers without quotes or separators: `150000`, not `"150k"`.
- `true` and `false` without quotes.
