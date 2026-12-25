# Job-alert extraction fixtures

Sample alert emails for the extractor in `../../content.js`. There is no JS test runner, so check them by hand in the browser. The sync script copies only the named extension files, so this folder never ships.

Each fixture's top comment gives the sender to pass and the expected result.

## Run a fixture

1. Open Gmail (`https://mail.google.com`) in Chrome with the Pipeline extension loaded, so the content script is injected.
2. Open DevTools > Console and switch the context dropdown from "top" to the Pipeline extension's content script.
3. Paste this, with the fixture file's contents between the backticks and its sender as the second argument:

   ```js
   copy(JSON.stringify(__pipelineJobAlerts.extractFromHTML(`PASTE FIXTURE HTML HERE`, "jobalerts-noreply@linkedin.com")));
   ```

4. Compare the copied JSON with the fixture's "Expected" comment.

`__pipelineJobAlerts.parseLink(url)` checks a single link.

## End-to-end check (Chrome, then Safari)

1. Open a real LinkedIn or Naukri job-alert email in Gmail, open the Pipeline extension popup, and click **Send to Pipeline Discover**. The popup reports how many jobs were sent.
2. Open Pipeline. The jobs appear in Discover, each labelled "via LinkedIn alert" (or Naukri or Indeed).
3. On one row, choose **Open Posting**, capture the page with the extension, and save it through the normal review. The alert row disappears from Discover.
4. Save a different alert row directly in Pipeline, and check that the new application has no description.
5. Repeat steps 1–4 in Safari with the Safari extension.

## Coverage

| Fixture | Checks |
| --- | --- |
| `linkedin-alert.html` | `/comm/jobs/view/<id>` and slugged links, image and "View job" links for the same job, "Company · Location" lines, footer links ignored |
| `naukri-alert.html` | `job-listings-...-<id>` links, experience and salary lines never used as the location |
| `indeed-alert.html` | `rc/clk` and `pagead/clk` links with `jk`, country host kept, tracking host dropped |
| `forwarded-linkedin.html` | Non-LinkedIn sender with two postings, Google redirect link |
| `non-alert.html` | One posting from a person returns no jobs |
