# Job-alert email listing three jobs

## Source

```text
From: JobBoard Alerts <alerts@jobboard.example>
Date: Sun, 20 Dec 2026 07:00
Subject: 3 new jobs for "mobile engineer"
Gmail message id: 18c6b3f1d9e20a77

New jobs matching your alert

Mobile Engineer, Payments · Corvid Pay · London (Hybrid)
£80k to £95k · https://jobboard.example/jobs/88213

Senior Android Engineer · Brightloop · Remote (UK)
https://jobboard.example/jobs/88247

Lead Mobile Engineer · Harbor & Pine · Manchester
£100k · https://jobboard.example/jobs/88302

Manage your alerts · Unsubscribe
```

## Import

```json
{
  "pipelineImport": 1,
  "source": { "kind": "email", "ref": "18c6b3f1d9e20a77", "receivedAt": "2026-12-20T07:00" },
  "items": [
    { "type": "application", "company": "Corvid Pay", "role": "Mobile Engineer, Payments",
      "location": "London (Hybrid)", "jobURL": "https://jobboard.example/jobs/88213",
      "salary": { "min": 80000, "max": 95000, "currency": "GBP" },
      "platform": "JobBoard", "jobSource": "jobPortal" },
    { "type": "application", "company": "Brightloop", "role": "Senior Android Engineer",
      "location": "Remote (UK)", "jobURL": "https://jobboard.example/jobs/88247",
      "platform": "JobBoard", "jobSource": "jobPortal" },
    { "type": "application", "company": "Harbor & Pine", "role": "Lead Mobile Engineer",
      "location": "Manchester", "jobURL": "https://jobboard.example/jobs/88302",
      "salary": { "min": 100000, "max": 100000, "currency": "GBP" },
      "platform": "JobBoard", "jobSource": "jobPortal" }
  ]
}
```
