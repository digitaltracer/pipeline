# Interview invite from a calendar event

## Source

```text
Calendar event
Event id: 5k2q9v8m1r0t7c3b
Title: Fernhill Robotics: Technical interview (Staff Backend Engineer)
When: Wednesday 16 December 2026, 11:00 to 12:30
Where: https://meet.example.com/fhr-tech-0416
Organizer: Dana Okafor <dana.okafor@fernhill.example>
Guests: Sam Rivera, Luis Moreno <luis.moreno@fernhill.example>, Mei Lin <mei.lin@fernhill.example>
Description:
Technical round 1 for the Staff Backend Engineer role. 90 minutes: a design
discussion with Luis and a coding exercise with Mei. Please have a code editor ready.
```

## Import

```json
{
  "pipelineImport": 1,
  "source": { "kind": "calendar", "ref": "5k2q9v8m1r0t7c3b" },
  "items": [
    { "type": "interview", "match": { "company": "Fernhill Robotics", "role": "Staff Backend Engineer" },
      "stage": "technicalRound1", "scheduledAt": "2026-12-16T11:00", "durationMinutes": 90,
      "with": ["Luis Moreno", "Mei Lin"], "location": "https://meet.example.com/fhr-tech-0416",
      "notes": "Design discussion with Luis, coding exercise with Mei. Have a code editor ready.",
      "evidence": "Technical round 1 for the Staff Backend Engineer role. 90 minutes" },
    { "type": "contact", "match": { "company": "Fernhill Robotics", "role": "Staff Backend Engineer" },
      "fullName": "Luis Moreno", "email": "luis.moreno@fernhill.example", "role": "interviewer" },
    { "type": "contact", "match": { "company": "Fernhill Robotics", "role": "Staff Backend Engineer" },
      "fullName": "Mei Lin", "email": "mei.lin@fernhill.example", "role": "interviewer" }
  ]
}
```
