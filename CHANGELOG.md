# Changelog

## [Unreleased]

### Added

- Added multi-URL AI job parsing, browser handoff for blocked pages, extension-captured AI review for authenticated job postings, and Gmail attachment handoff into AI review. Captures stay queued until the application and its attachments are saved or you discard them, a retry after a failed save updates the same application without duplicating attachments, skipped attachments are reported, a full capture queue is refused with an error in the extension, and the AI Parse tab shows how many more captures are waiting. A captured job's saved description is the posting text the extension captured, with the AI summary used only when the capture has none, and the posted and deadline dates the extension captured carry through to the saved application.

### Changed

- AI resume tailoring can no longer change your name, contact details, education, or an experience entry's title, company, location or dates, and can no longer add, replace or remove whole experience entries.
- Batch prep no longer saves AI-tailored resumes on its own. Its resume changes wait for review in the resume editor (no new AI call, no API key needed), queued jobs show "Resume changes ready for review" with a Review Resume button, outdated proposals are discarded with an offer to regenerate, and batch cover letters are written from the master resume.
- Company research only keeps sources backed by a real search citation: uncited AI answers are dropped and the run no longer reports full success, citation excerpts contain only the cited snippet, and domain checks require the exact host or a subdomain, so look-alike domains are no longer treated as the company's site. Site-restricted searches now pass the allowed domains to OpenAI's web search and apply the same exact-host check to every provider's citations, and Gemini's Google redirect links are resolved to their real address before the check.
- Queued jobs whose application deadline has passed move to a collapsed Expired section in Upcoming instead of today's queue or the backlog, and the daily queue reminder skips them. Changing a job's location, salary or currency, or your salary and location preferences, now updates its salary, location and overall match scores immediately without a new AI call.
