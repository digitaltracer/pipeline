import XCTest
import PipelineMCPCore
@testable import PipelineKit

/// The MCP tools describe the import format with a JSON schema; the decoder decides. These keep them in step.
final class PipelineMCPSchemaTests: XCTestCase {
    /// The fields the decoder accepts at a path, read from its refusal of a field that doesn't exist.
    private func allowedFields(in document: [String: Any], at path: String) throws -> Set<String> {
        do {
            _ = try PipelineImportDecoder.decode(object: document)
            XCTFail("An unknown field was accepted at \(path)")
            return []
        } catch let error as PipelineImportDecodingError {
            let issue = try XCTUnwrap(error.issues.first { $0.path == path }, "\(error.issues)")
            let list = try XCTUnwrap(issue.message.components(separatedBy: "Allowed: ").last)
            return Set(list.trimmingCharacters(in: CharacterSet(charactersIn: ".")).components(separatedBy: ", "))
        }
    }

    private func properties(_ schema: [String: Any]) -> Set<String> {
        Set((schema["properties"] as? [String: Any] ?? [:]).keys)
    }

    private func variants() throws -> [String: [String: Any]] {
        let items = try XCTUnwrap((PipelineImportSchema.document["properties"] as? [String: Any])?["items"] as? [String: Any])
        let list = try XCTUnwrap((items["items"] as? [String: Any])?["anyOf"] as? [[String: Any]])
        return Dictionary(uniqueKeysWithValues: list.compactMap { variant in
            ((variant["properties"] as? [String: Any])?["type"] as? [String: Any])?["const"] as? String
        }.enumerated().map { ($0.element, list[$0.offset]) })
    }

    func testEveryItemTypeHasTheDecodersFields() throws {
        let variants = try variants()
        XCTAssertEqual(Set(variants.keys), Set(PipelineImportItemType.allCases.map(\.rawValue)))

        for (type, schema) in variants {
            let document: [String: Any] = [
                "pipelineImport": 1,
                "source": ["kind": "email", "ref": "m1"],
                "items": [["type": type, "notAField": true]],
            ]
            let allowed = try allowedFields(in: document, at: "items[0].notAField")
            XCTAssertEqual(properties(schema), allowed, type)
        }
    }

    func testTheDocumentSourceMatchAndSalaryHaveTheDecodersFields() throws {
        let document = PipelineImportSchema.document
        let top = document["properties"] as? [String: Any] ?? [:]
        XCTAssertEqual(
            properties(document),
            try allowedFields(in: ["pipelineImport": 1, "source": ["kind": "email", "ref": "m1"], "items": [], "notAField": 1], at: "notAField")
        )
        XCTAssertEqual(
            properties(try XCTUnwrap(top["source"] as? [String: Any])),
            try allowedFields(in: ["pipelineImport": 1, "source": ["kind": "email", "ref": "m1", "notAField": 1], "items": []], at: "source.notAField")
        )
        XCTAssertEqual(
            properties(PipelineImportSchema.match),
            try allowedFields(in: [
                "pipelineImport": 1, "source": ["kind": "email", "ref": "m1"],
                "items": [["type": "task", "title": "x", "match": ["company": "Acme", "notAField": 1]]],
            ], at: "items[0].match.notAField")
        )
        let salary = try XCTUnwrap(PipelineImportSchema.itemFields["application"]?["salary"] as? [String: Any])
        XCTAssertEqual(
            properties(salary),
            try allowedFields(in: [
                "pipelineImport": 1, "source": ["kind": "email", "ref": "m1"],
                "items": [["type": "application", "company": "Acme", "role": "iOS", "salary": ["min": 1, "notAField": 1]]],
            ], at: "items[0].salary.notAField")
        )
    }

    func testTheSchemasValuesAreOnesTheDecoderAccepts() throws {
        XCTAssertEqual(PipelineImportSchema.sourceKinds, PipelineImportSource.Kind.allCases.map(\.rawValue))
        XCTAssertEqual(PipelineImportSchema.currencies, Currency.allCases.map(\.rawValue))

        var items: [[String: Any]] = [["type": "application", "company": "Acme", "role": "iOS Engineer"]]
        for status in PipelineImportSchema.statuses {
            items.append(["type": "status", "match": ["company": "Acme"], "status": status, "evidence": "e"])
        }
        for (offset, stage) in PipelineImportSchema.stages.enumerated() {
            items.append(["type": "interview", "match": ["company": "Acme"], "stage": stage, "scheduledAt": "2026-12-1\(offset)T10:00", "evidence": "e"])
        }
        for role in PipelineImportSchema.contactRoles {
            items.append(["type": "contact", "match": ["company": "Acme"], "fullName": "P \(role)", "role": role])
        }
        for kind in PipelineImportSchema.activityKinds {
            items.append(["type": "activity", "match": ["company": "Acme"], "kind": kind, "occurredAt": "2026-12-08", "summary": "s"])
        }
        for source in PipelineImportSchema.jobSources {
            items.append(["type": "application", "company": "Acme \(source)", "role": "iOS", "jobSource": source])
        }
        let decoded = try PipelineImportDecoder.decode(object: [
            "pipelineImport": 1, "source": ["kind": "web", "ref": "r"], "items": items,
        ])
        XCTAssertEqual(decoded.items.count, items.count)
        for case .interview(let fields) in decoded.items.map(\.payload) {
            if case .custom(let name) = fields.stage {
                XCTFail("Stage \(name) was read as a custom stage")
            }
        }
    }
}
