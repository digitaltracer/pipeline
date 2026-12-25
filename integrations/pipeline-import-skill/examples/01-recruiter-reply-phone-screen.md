# Recruiter reply that schedules a phone screen

## Source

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

## Import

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
