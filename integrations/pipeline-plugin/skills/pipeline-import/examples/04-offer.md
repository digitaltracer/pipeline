# Offer email

## Source

```text
From: Grace Albright <grace@tidewaterhealth.example>
Date: Fri, 18 Dec 2026 09:15
Subject: Offer: Senior Data Engineer
Gmail message id: 18c5d2e9a0b37f14

Hi Sam,

I'm delighted to offer you the Senior Data Engineer position at Tidewater Health.
The offer includes a base salary of $172,000 per year, a $15,000 signing bonus
and 25 days of paid time off. The role is hybrid, with two days a week in our
Boston office. The formal letter is attached. Please let us know by
January 4 whether you accept.

Warmly,
Grace Albright
Head of Data, Tidewater Health
```

## Import

```json
{
  "pipelineImport": 1,
  "source": { "kind": "email", "ref": "18c5d2e9a0b37f14", "receivedAt": "2026-12-18T09:15" },
  "items": [
    { "type": "status", "match": { "company": "Tidewater Health", "role": "Senior Data Engineer" },
      "status": "offered", "occurredAt": "2026-12-18",
      "evidence": "I'm delighted to offer you the Senior Data Engineer position at Tidewater Health." },
    { "type": "offer", "match": { "company": "Tidewater Health", "role": "Senior Data Engineer" },
      "currency": "USD", "base": 172000, "bonus": 15000, "paidTimeOff": "25 days",
      "remotePolicy": "Hybrid, 2 days a week in the Boston office",
      "evidence": "a base salary of $172,000 per year, a $15,000 signing bonus and 25 days of paid time off" },
    { "type": "task", "match": { "company": "Tidewater Health", "role": "Senior Data Engineer" },
      "title": "Reply to the Tidewater Health offer", "dueDate": "2027-01-04" },
    { "type": "contact", "match": { "company": "Tidewater Health", "role": "Senior Data Engineer" },
      "fullName": "Grace Albright", "email": "grace@tidewaterhealth.example",
      "title": "Head of Data", "role": "hiringManager" },
    { "type": "activity", "match": { "company": "Tidewater Health", "role": "Senior Data Engineer" },
      "kind": "email", "occurredAt": "2026-12-18T09:15", "subject": "Offer: Senior Data Engineer",
      "summary": "Grace sent the offer and asked for an answer by 4 January.",
      "contactEmail": "grace@tidewaterhealth.example" }
  ]
}
```
