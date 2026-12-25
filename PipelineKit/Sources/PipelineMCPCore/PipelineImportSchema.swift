import Foundation

/// The JSON schema of a "Pipeline import v1", the input of preview_import and submit_import.
/// PipelineKit's decoder is the authority; a PipelineKit test holds the two together.
public enum PipelineImportSchema {
    public static let sourceKinds = ["email", "calendar", "web", "linkedin", "other"]
    public static let statuses = ["saved", "applied", "interviewing", "offered", "rejected", "archived"]
    public static let stages = [
        "phoneScreen", "technicalRound1", "technicalRound2", "designChallenge",
        "systemDesign", "hrRound", "finalRound", "offerExtended",
    ]
    public static let contactRoles = ["recruiter", "hiringManager", "interviewer", "referrer", "other"]
    public static let activityKinds = ["email", "call", "text", "note"]
    public static let jobSources = ["agent", "hr", "jobPortal", "companyWebsite", "referral"]
    public static let currencies = ["USD", "INR", "EUR", "GBP"]

    static let day = "The user's local day, like 2026-12-11."
    static let dayOrTime = "The user's local day (2026-12-11) or local time (2026-12-11T15:00). No time zone."

    /// Fields every item may carry besides its own.
    public static let commonItemFields = ["type", "key", "match", "evidence"]

    /// Each item type's own fields, required ones first.
    public static let itemFields: [String: [String: Any]] = [
        "application": [
            "company": text("Company name."),
            "role": text("Job title."),
            "location": text("City, region or Remote."),
            "jobURL": text("The posting's URL."),
            "jobDescription": text("The posting's text, up to 30,000 characters."),
            "salary": [
                "type": "object",
                "description": "The posted pay range, yearly, in whole units.",
                "properties": [
                    "min": integer("Lowest yearly base.", minimum: 0),
                    "max": integer("Highest yearly base.", minimum: 0),
                    "currency": ["type": "string", "enum": currencies],
                ] as [String: Any],
                "additionalProperties": false,
            ] as [String: Any],
            "platform": text("Where the posting was found, such as LinkedIn or Greenhouse."),
            "jobSource": ["type": "string", "enum": jobSources, "description": "How the job reached the user."],
            "postedAt": text("When it was posted. \(day)"),
            "deadline": text("Application deadline. \(day)"),
            "applyQueue": ["type": "boolean", "description": "True to put it on the user's apply queue."],
        ],
        "status": [
            "status": text("One of \(statuses.joined(separator: ", ")), or one of the user's own statuses."),
            "occurredAt": text("When it changed. \(dayOrTime)"),
        ],
        "interview": [
            "scheduledAt": text("Start time, with a time: 2026-12-11T15:00, local."),
            "stage": text("One of \(stages.joined(separator: ", ")), or a short name of your own."),
            "durationMinutes": integer("Length in minutes, 5 to 720.", minimum: 5, maximum: 720),
            "with": ["type": "array", "items": ["type": "string"], "maxItems": 20, "description": "Names of the interviewers."],
            "location": text("Video link, phone number or address."),
            "notes": text("Anything the user should know for it."),
        ],
        "contact": [
            "fullName": text("The person's name."),
            "email": text("Their email address."),
            "phone": text("Their phone number."),
            "title": text("Their job title."),
            "linkedInURL": text("Their LinkedIn profile URL."),
            "role": ["type": "string", "enum": contactRoles, "description": "Their part in this application. Default other."],
        ],
        "activity": [
            "kind": ["type": "string", "enum": activityKinds],
            "occurredAt": text("When it happened. \(dayOrTime)"),
            "subject": text("An email's subject line. Emails only."),
            "summary": text("One or two sentences in your words. Required for call, text and note. Never the whole email."),
            "contactEmail": text("Who it was with, by email, to link the contact."),
            "contactName": text("Who it was with, by name."),
        ],
        "followUp": [
            "date": ["type": ["string", "null"], "description": "Next follow-up. \(dayOrTime) Null clears it."] as [String: Any],
        ],
        "task": [
            "title": text("What needs doing, short."),
            "dueDate": text("When it's due. \(dayOrTime)"),
            "notes": text("Extra detail."),
        ],
        "offer": [
            "currency": ["type": "string", "enum": currencies],
            "base": integer("Yearly base salary.", minimum: 0),
            "bonus": integer("Yearly bonus.", minimum: 0),
            "equity": integer("Equity value per year.", minimum: 0),
            "paidTimeOff": text("Paid time off, as written."),
            "remotePolicy": text("Remote, hybrid or office policy, as written."),
        ],
    ]

    public static let itemRequired: [String: [String]] = [
        "application": [],
        "status": ["match", "status", "evidence"],
        "interview": ["match", "scheduledAt", "evidence"],
        "contact": ["match", "fullName"],
        "activity": ["match", "kind", "occurredAt"],
        "followUp": ["match", "date"],
        "task": ["match", "title"],
        "offer": ["match", "evidence"],
    ]

    static let itemDescriptions: [String: String] = [
        "application": "Add a job, or fill in empty fields on the matching one. Needs company and role, or jobURL; it matches on those itself.",
        "status": "Change the application's status, through Pipeline's own rules. Waits for the user to confirm.",
        "interview": "Add an interview. Waits for the user to confirm.",
        "contact": "Add or update a person and link them to the application.",
        "activity": "Log an email, call, text or note on the timeline.",
        "followUp": "Set or clear the next follow-up date.",
        "task": "Add a task to the application.",
        "offer": "Fill in offer details. Waits for the user to confirm.",
    ]

    static let typeOrder = ["application", "status", "interview", "contact", "activity", "followUp", "task", "offer"]

    public static var match: [String: Any] {
        [
            "type": "object",
            "description": "Which application the item is about, by keys found in the source. Give jobURL, or company and role, or a contactEmail already linked to it; or an applicationID from find_applications.",
            "properties": [
                "applicationID": text("An id returned by find_applications or get_application."),
                "jobURL": text("The posting's URL."),
                "company": text("Company name."),
                "role": text("Job title, with company."),
                "contactEmail": text("Email of a contact already linked to the application."),
            ] as [String: Any],
            "additionalProperties": false,
        ]
    }

    static func itemSchema(_ type: String) -> [String: Any] {
        var properties: [String: Any] = [
            "type": ["type": "string", "const": type],
            "key": text("Optional. Your own name for this item within the source, if it has no natural one."),
            "match": match,
            "evidence": text("A short line quoted from the source that shows this. Required for status, interview and offer."),
        ]
        for (name, schema) in itemFields[type] ?? [:] {
            properties[name] = schema
        }
        return [
            "type": "object",
            "description": itemDescriptions[type] ?? "",
            "properties": properties,
            "required": ["type"] + (itemRequired[type] ?? []),
            "additionalProperties": false,
        ]
    }

    /// The whole document, used as the tools' input schema.
    public static var document: [String: Any] {
        [
            "type": "object",
            "properties": [
                "pipelineImport": ["type": "integer", "const": 1, "description": "The format version. Always 1."],
                "source": [
                    "type": "object",
                    "description": "Where the items were read from. Pipeline keeps a receipt per source and item, so sending the same source again skips what it already applied.",
                    "properties": [
                        "kind": ["type": "string", "enum": sourceKinds],
                        "ref": text("A stable id for the source: the email's message id, the event id, or the page URL."),
                        "url": text("A link to the source, if it has one."),
                        "receivedAt": text("When the email or invite arrived. \(dayOrTime)"),
                    ] as [String: Any],
                    "required": ["kind", "ref"],
                    "additionalProperties": false,
                ] as [String: Any],
                "items": [
                    "type": "array",
                    "minItems": 1,
                    "maxItems": 50,
                    "description": "What to record, in order. An item can refer to an application added by an earlier item with the same company and role.",
                    "items": ["anyOf": typeOrder.map(itemSchema)],
                ] as [String: Any],
            ] as [String: Any],
            "required": ["pipelineImport", "source", "items"],
            "additionalProperties": false,
        ]
    }

    private static func text(_ description: String) -> [String: Any] {
        ["type": "string", "description": description]
    }

    private static func integer(_ description: String, minimum: Int? = nil, maximum: Int? = nil) -> [String: Any] {
        var schema: [String: Any] = ["type": "integer", "description": description]
        if let minimum { schema["minimum"] = minimum }
        if let maximum { schema["maximum"] = maximum }
        return schema
    }
}
