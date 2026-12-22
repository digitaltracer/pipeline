# Contact introduction

## Source

```text
From: Rachel Kim <rachel.kim@gmail.example>
To: Sam Rivera, Tomas Varga <tomas@orbitalfoods.example>
Date: Thu, 17 Dec 2026 18:32
Subject: Intro: Sam <> Tomas (Orbital Foods)
Gmail message id: 18c5a0f4b8d61e29

Tomas, meet Sam, the iOS engineer I mentioned. Sam saw the Mobile Lead opening
at Orbital Foods and would love to hear more.

Sam, Tomas is VP of Engineering at Orbital Foods and is hiring for the
Mobile Lead role. I'll let you two take it from here.

Rachel
```

## Import

```json
{
  "pipelineImport": 1,
  "source": { "kind": "email", "ref": "18c5a0f4b8d61e29", "receivedAt": "2026-12-17T18:32" },
  "items": [
    { "type": "application", "company": "Orbital Foods", "role": "Mobile Lead", "jobSource": "referral" },
    { "type": "contact", "match": { "company": "Orbital Foods", "role": "Mobile Lead" },
      "fullName": "Tomas Varga", "email": "tomas@orbitalfoods.example",
      "title": "VP of Engineering", "role": "hiringManager" },
    { "type": "contact", "match": { "company": "Orbital Foods", "role": "Mobile Lead" },
      "fullName": "Rachel Kim", "email": "rachel.kim@gmail.example", "role": "referrer" },
    { "type": "activity", "match": { "company": "Orbital Foods", "role": "Mobile Lead" },
      "kind": "email", "occurredAt": "2026-12-17T18:32", "subject": "Intro: Sam <> Tomas (Orbital Foods)",
      "summary": "Rachel introduced Sam to Tomas, who is hiring for the Mobile Lead role.",
      "contactEmail": "rachel.kim@gmail.example", "contactName": "Rachel Kim" }
  ]
}
```
