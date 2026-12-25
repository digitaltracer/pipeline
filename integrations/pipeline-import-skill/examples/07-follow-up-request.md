# Follow-up date from an email

## Source

```text
From: Owen Hart <owen.hart@saltmarsh.example>
Date: Wed, 9 Dec 2026 14:20
Subject: Re: Engineering Manager role
Gmail message id: 18c3e7a2c5b19d02

Hi Sam,

Thanks for the chat yesterday. We're still meeting candidates and expect to
decide by 18 December. If you haven't heard from me by then, please check in
on Monday 21 December.

Owen
```

## Import

```json
{
  "pipelineImport": 1,
  "source": { "kind": "email", "ref": "18c3e7a2c5b19d02", "receivedAt": "2026-12-09T14:20" },
  "items": [
    { "type": "followUp", "match": { "company": "Saltmarsh", "role": "Engineering Manager", "contactEmail": "owen.hart@saltmarsh.example" },
      "date": "2026-12-21" },
    { "type": "activity", "match": { "company": "Saltmarsh", "role": "Engineering Manager", "contactEmail": "owen.hart@saltmarsh.example" },
      "kind": "email", "occurredAt": "2026-12-09T14:20", "subject": "Re: Engineering Manager role",
      "summary": "Owen expects a decision by 18 December and asked Sam to check in on 21 December if there's no news.",
      "contactEmail": "owen.hart@saltmarsh.example", "contactName": "Owen Hart" }
  ]
}
```
