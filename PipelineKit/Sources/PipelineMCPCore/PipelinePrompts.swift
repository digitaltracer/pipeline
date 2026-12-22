import Foundation

/// Prompts the user can start from Claude's slash menu.
public struct PipelinePrompt {
    public struct Argument {
        public let name: String
        public let description: String
        public let required: Bool
    }

    public let name: String
    public let title: String
    public let description: String
    public let arguments: [Argument]
    let text: ([String: String]) -> String

    var definition: [String: Any] {
        [
            "name": name,
            "title": title,
            "description": description,
            "arguments": arguments.map { ["name": $0.name, "description": $0.description, "required": $0.required] as [String: Any] },
        ]
    }

    func message(arguments values: [String: String]) -> [String: Any] {
        [
            "description": description,
            "messages": [["role": "user", "content": ["type": "text", "text": text(values)]]],
        ]
    }
}

private func value(_ values: [String: String], _ key: String) -> String? {
    guard let raw = values[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
    return raw
}

public enum PipelinePrompts {
    public static let all: [PipelinePrompt] = [
        PipelinePrompt(
            name: "check-inbox",
            title: "Check my inbox",
            description: "Read job-related email since a date and send the updates to Pipeline.",
            arguments: [.init(name: "since", description: "A local day like 2026-12-01. Default: the last 7 days.", required: false)],
            text: { values in
                let since = value(values, "since").map { "since \($0)" } ?? "from the last 7 days"
                return """
                Go through my email \(since) and update Pipeline with anything about my job search: recruiter replies, \
                interview invites, rejections, offers and application confirmations. Skip newsletters and job alerts.

                1. Call pipeline_overview, then find_applications for each company you find, so updates land on the right application.
                2. Send one submit_import per email, with source kind "email" and the message id as ref. Use the email's \
                own dates and times, in my local time. Quote the line that shows each status change, interview or offer as its evidence.
                3. Log each email as an activity with its subject and a one-line summary, never the whole body. \
                Add the people who wrote as contacts, and set a follow-up date when a reply is owed.
                4. Finish with a short list: what was saved, what waits for my review in Pipeline, and anything you weren't sure about.
                """
            }
        ),
        PipelinePrompt(
            name: "add-this-job",
            title: "Add this job",
            description: "Save the job posting open in the browser, or at a link, to Pipeline.",
            arguments: [.init(name: "url", description: "The posting's URL. Default: the page open in the browser.", required: false)],
            text: { values in
                let page = value(values, "url").map { "the job posting at \($0)" } ?? "the job posting open in my browser"
                return """
                Read \(page) and save it to Pipeline.

                1. Call find_applications with its URL and with its company, so you don't add it twice.
                2. Send it with submit_import as one application item, with source kind "web" and the page URL as ref: \
                company, role, location, job URL, salary range and currency if posted, platform, the posting and deadline \
                dates if shown, and the description text.
                3. Tell me what was saved, or which existing application it filled in.
                """
            }
        ),
        PipelinePrompt(
            name: "catch-up",
            title: "Catch up",
            description: "What changed in the job search lately and what is due this week.",
            arguments: [],
            text: { _ in
                """
                Catch me up on my job search from Pipeline. Call pipeline_overview, and get_application for anything with an \
                interview or follow-up this week. Tell me briefly what changed in the last 7 days, then what is due this week: \
                interviews with their prep, follow-ups owed, open tasks, and items waiting for my review in Pipeline. \
                Don't change anything.
                """
            }
        ),
    ]

    public static let byName: [String: PipelinePrompt] = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
}
