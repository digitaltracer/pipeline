# Add to Pipeline with Claude (Shortcuts)

This shortcut sends an email or a job page to Claude, which writes a Pipeline import, and then opens that import on Pipeline's review screen. It works on the iPhone without a Mac or a server. Nothing changes in Pipeline until you tap Apply.

## What Pipeline offers to Shortcuts

Pipeline adds three actions. They show under Pipeline in the Shortcuts app and in Spotlight. Siri can run them too.

| Action | Takes | Does |
|---|---|---|
| Import into Pipeline | Text: an assistant's reply, or the import itself | Opens Pipeline on the review screen with that import. Prose and a ```json fence around the import are fine. |
| Show Imports Waiting for Review | Nothing | Opens the list of imports waiting for review. |
| Open Application | An application | Opens that application. While app lock is on, Shortcuts and Siri can't list or search your applications. |

Siri phrases include "Import into Pipeline", "Show Pipeline imports" and "Open Acme in Pipeline".

## You need

- Pipeline on the iPhone.
- The Claude app, signed in, on iOS 18 or later. Its "Ask Claude" action uses the app's default model and counts toward your Claude usage.

## Build it

1. Open Shortcuts, tap **+**, and name the shortcut "Add to Pipeline with Claude".
2. Tap the shortcut's name, then **Details**, and turn on **Show in Share Sheet**. Back in the editor, the first block reads "Receive … input from Share Sheet". Set it to **Text** and **URLs**. Set "If there's no input" to **Get Clipboard**, so you can also copy an email and run the shortcut from the Home Screen.
3. Add **Text** and paste the prompt below into it. Replace the two placeholders with variables:
   - `[today]`: tap it and insert **Current Date**.
   - `[input]`: insert **Shortcut Input**.
4. Add **Ask Claude** from the Claude app. Put the **Text** from step 3 in its message.
5. Add **Import into Pipeline**. It should read "Import *Response* into Pipeline". If it doesn't, tap the field and pick the output of Ask Claude.
6. Run it once from the editor with an email copied to the clipboard. Pipeline should open on "Review import".

To use it from Mail, select the email's text, tap **Share**, and pick the shortcut. Mail shares the selected text. From Safari, share the page and the shortcut gets its URL (see "Job pages" below).

## The prompt

````text
Turn the text at the end into one Pipeline import for my job tracker. If you have the Pipeline import Skill, follow it. Reply with one ```json block and nothing else.

Shape: {"pipelineImport": 1, "source": {"kind": "email|calendar|web|linkedin|other", "ref": "message id, page URL, or subject and date"}, "items": [...]}
Every item has "type". Every item except application has "match": {"company": "...", "role": "..."} or {"jobURL": "..."}.
- application: company, role, location, jobURL, salary {min, max, currency USD|EUR|GBP|INR}, deadline, jobDescription (job pages only: the posting's full text copied word for word, up to 30,000 characters; leave out menus and footers)
- status: status (saved|applied|interviewing|offered|rejected|archived), occurredAt, evidence
- interview: scheduledAt, stage (phoneScreen|technicalRound1|technicalRound2|systemDesign|hrRound|finalRound), durationMinutes, with [names], location, evidence
- contact: fullName, email, title, role (recruiter|hiringManager|interviewer|referrer|other)
- activity: kind (email|call|text|note), occurredAt, subject, summary
- followUp: date
- task: title, dueDate
- offer: currency, base, bonus, evidence
Rules: write dates as 2026-12-11 or 2026-12-11T15:00, my local time; today is [today]. "evidence" copies the source's exact words. Summaries in your own words, never the email body; jobDescription is the exception and is never shortened. Leave out anything the text doesn't say. Use no other field names. I am not a contact.

Text:
[input]
````

The full rules are in the Pipeline import Skill (`integrations/pipeline-import-skill/`). The prompt holds just enough of them to work when the Skill isn't installed.

## Job pages

Claude may not be able to open a link from this action, so give it the page's text:

1. In step 2, also tick **Safari web pages**.
2. Before the Text block, add **Run JavaScript on Web Page** with the Shortcut Input and this script:

   ```js
   completion(location.href + "\n\n" + document.body.innerText.slice(0, 40000));
   ```

3. Use that action's result as `[input]` in the prompt instead of Shortcut Input.

Shortcuts asks once to allow scripts. If it doesn't, turn on **Allow Running Scripts** under Settings › Apps › Shortcuts › Advanced. This reads the page as Safari shows it, so pages that build themselves with JavaScript still work. The script runs only in Safari, and only when you share a page from there.

## ChatGPT instead of Claude

On iOS 26 or later with Apple Intelligence, Shortcuts has a **Use Model** action. Choose **ChatGPT Extension** as the model, then build the same shortcut with Use Model in place of Ask Claude. Set its output to **Text** and turn off **Follow Up**. The ChatGPT extension must be turned on in Settings › Apple Intelligence & Siri.

The ChatGPT app has its own Shortcuts actions. Whether one takes a prompt and returns the reply as text wasn't checked. If yours does, it fits in step 4 the same way.

## Checked, and not checked

Checked on 21 December 2026:

- The three Pipeline actions are built into the app for iPhone and Mac. The import action opens the review screen in a test copy of Pipeline, and applying from there works.
- The prompt, run through the Claude command-line tool on three made-up sources (a recruiter reply, a job page, a rejection), gave imports that Pipeline reads without errors.

Not checked:

- The shortcut itself, end to end, on a phone with the Claude app.
- What "Ask Claude" returns. Claude's help page ([Claude app intents and Shortcuts](https://support.claude.com/en/articles/10263469)) names the action and says it runs "without opening the Claude app". It doesn't say what the output is. Its example passes a summary on to the next action, so the output should be the reply as text.
- Whether "Ask Claude" can use your Skills or connectors, and any limit on how long the input can be.
- Whether "Ask Claude" exists in the Claude app on the Mac. Pipeline's actions work on the Mac.
- The ChatGPT app's own actions, and the Use Model action with this prompt.
- The job-page steps with Run JavaScript on Web Page.
- Sharing from Mail with nothing selected. Mail may share nothing useful, so select the text first or copy it.
