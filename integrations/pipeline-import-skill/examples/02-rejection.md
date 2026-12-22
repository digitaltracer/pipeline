# Rejection

## Source

```text
From: Talent Team <careers@northwindlabs.example>
Date: Mon, 14 Dec 2026 16:05
Subject: Your application for Product Designer
Gmail message id: 18c4a1b07e2f9c31

Hi Sam,

Thank you for your interest in the Product Designer position at Northwind Labs
and for the time you spent with us. After careful review, we have decided to
move forward with other candidates whose experience more closely matches our
needs. We'll keep your details on file for future openings.

Kind regards,
Northwind Labs Talent Team
```

## Import

```json
{
  "pipelineImport": 1,
  "source": { "kind": "email", "ref": "18c4a1b07e2f9c31", "receivedAt": "2026-12-14T16:05" },
  "items": [
    { "type": "status", "match": { "company": "Northwind Labs", "role": "Product Designer" },
      "status": "rejected", "occurredAt": "2026-12-14",
      "evidence": "we have decided to move forward with other candidates whose experience more closely matches our needs" },
    { "type": "activity", "match": { "company": "Northwind Labs", "role": "Product Designer" },
      "kind": "email", "occurredAt": "2026-12-14T16:05",
      "subject": "Your application for Product Designer",
      "summary": "Northwind Labs declined the application after review.",
      "contactEmail": "careers@northwindlabs.example" }
  ]
}
```
