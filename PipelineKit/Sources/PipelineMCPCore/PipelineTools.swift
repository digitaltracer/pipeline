import Foundation

/// One MCP tool and the bridge method it calls. Arguments pass straight through as the method's params.
public struct PipelineTool {
    public let name: String
    public let title: String
    public let description: String
    public let method: PipelineBridgeMethod
    public let inputSchema: [String: Any]
    public let readOnly: Bool
    public let idempotent: Bool

    var definition: [String: Any] {
        [
            "name": name,
            "title": title,
            "description": description,
            "inputSchema": inputSchema,
            "annotations": [
                "title": title,
                "readOnlyHint": readOnly,
                // Nothing here deletes; the worst a write does is change a field the user can change back.
                "destructiveHint": false,
                "idempotentHint": readOnly || idempotent,
                "openWorldHint": false,
            ] as [String: Any],
        ]
    }
}

private func object(_ properties: [String: Any], required: [String] = []) -> [String: Any] {
    var schema: [String: Any] = ["type": "object", "properties": properties, "additionalProperties": false]
    if !required.isEmpty { schema["required"] = required }
    return schema
}

private func string(_ description: String) -> [String: Any] {
    ["type": "string", "description": description]
}

private func limit(default value: Int, maximum: Int) -> [String: Any] {
    ["type": "integer", "minimum": 1, "maximum": maximum, "description": "At most this many. Default \(value)."]
}

private let importNotes = """
The argument is one Pipeline import: a source (what you read: an email, an invite, a page) and its items. \
Dates are the user's local time with no time zone: days as 2026-12-11, times as 2026-12-11T15:00. \
Match items to applications by keys you can see in the source (jobURL, or company and role, or a contact's email), \
or by an applicationID from find_applications. Call find_applications before sending a status or interview item, \
so it lands on the right application. Status, interview and offer items need an evidence line quoted from the source. \
Items are numbered by their position in items, from 0, as in error paths like items[0].status.
"""

public enum PipelineTools {
    public static let all: [PipelineTool] = [
        PipelineTool(
            name: "pipeline_overview",
            title: "Pipeline overview",
            description: "The user's job search at a glance: applications per status, interviews in the next 7 days, follow-ups due, open tasks due this week, the apply queue, applications changed in the last 7 days, and how many imported items wait for review in Pipeline. Start here.",
            method: .overview,
            inputSchema: object([:]),
            readOnly: true, idempotent: true
        ),
        PipelineTool(
            name: "find_applications",
            title: "Find applications",
            description: "Applications matching text, company, status or job URL, most recently changed first, with ids, company, role, status and last activity. Every filter is optional; with none it lists the latest. Call this before sending a status or interview item, and use the ids with get_application or as match.applicationID.",
            method: .findApplications,
            inputSchema: object([
                "query": string("Text to look for in company, role, location or job URL."),
                "company": string("Company name, ignoring case and suffixes like Inc."),
                "status": string("saved, applied, interviewing, offered, rejected, archived, or one of the user's own statuses."),
                "jobURL": string("The posting's URL, exactly."),
                "limit": limit(default: 20, maximum: 100),
            ]),
            readOnly: true, idempotent: true
        ),
        PipelineTool(
            name: "get_application",
            title: "Get an application",
            description: "One application in full: its fields, contacts, upcoming interviews, open tasks and the last 20 timeline entries.",
            method: .getApplication,
            inputSchema: object(["id": string("An application id from find_applications.")], required: ["id"]),
            readOnly: true, idempotent: true
        ),
        PipelineTool(
            name: "find_contacts",
            title: "Find contacts",
            description: "People in Pipeline by name, email or company, with the applications each is linked to.",
            method: .findContacts,
            inputSchema: object([
                "query": string("Text to look for in name, email, company or title."),
                "email": string("An email address, exactly."),
                "company": string("Company name."),
                "limit": limit(default: 20, maximum: 100),
            ]),
            readOnly: true, idempotent: true
        ),
        PipelineTool(
            name: "preview_import",
            title: "Preview an import",
            description: "Checks a Pipeline import and says, item by item, which application it matches and what it would change, without saving anything. \(importNotes)",
            method: .previewImport,
            inputSchema: PipelineImportSchema.document,
            readOnly: true, idempotent: true
        ),
        PipelineTool(
            name: "submit_import",
            title: "Send to Pipeline",
            description: "Checks a Pipeline import and saves it. New jobs, contacts, notes, tasks and follow-up dates are saved at once. Status changes, interviews, offers and anything Pipeline can't match wait for the user to confirm in Pipeline's review screen. Returns what was saved, what waits for review, and what was skipped and why; sending the same source again skips what was already applied. While Pipeline is locked nothing is read or saved: every item waits for review until the user unlocks it. If the import has mistakes nothing is saved and every problem is listed with its path, so fix them all and send it again. \(importNotes)",
            method: .submitImport,
            inputSchema: PipelineImportSchema.document,
            readOnly: false, idempotent: true
        ),
    ]

    public static let byName: [String: PipelineTool] = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })
}
