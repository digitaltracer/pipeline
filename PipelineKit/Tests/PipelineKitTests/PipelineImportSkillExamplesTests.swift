import Foundation
import Testing
@testable import PipelineKit

private let skillFolder = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("integrations/pipeline-import-skill")

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

private func exampleFiles() throws -> [URL] {
    try FileManager.default
        .contentsOfDirectory(at: skillFolder.appendingPathComponent("examples"), includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "md" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

/// The body of the one ```json block in an example.
private func importBlock(in markdown: String) -> String? {
    let blocks = markdown.components(separatedBy: "```json\n").dropFirst()
    guard blocks.count == 1, let block = blocks.first, let end = block.range(of: "\n```") else { return nil }
    return String(block[..<end.lowerBound])
}

private func decodeOrDescribe(_ text: String) -> String? {
    do {
        _ = try PipelineImportDecoder.decode(text: text, options: PipelineImportDecodingOptions(calendar: utc))
        return nil
    } catch {
        return error.localizedDescription
    }
}

@Test func everySkillExampleDecodes() throws {
    let files = try exampleFiles()
    #expect(files.count >= 8)

    for file in files {
        let markdown = try String(contentsOf: file, encoding: .utf8)
        #expect(markdown.contains("## Source"), "\(file.lastPathComponent) has no source text")
        guard let json = importBlock(in: markdown) else {
            Issue.record("\(file.lastPathComponent) needs exactly one json block")
            continue
        }
        let problem = decodeOrDescribe(json)
        #expect(problem == nil, "\(file.lastPathComponent): \(problem ?? "")")
    }
}

@Test func schemaFieldsMatchTheDecoder() throws {
    let data = try Data(contentsOf: skillFolder.appendingPathComponent("pipeline-import.schema.json"))
    let schema = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let defs = try #require(schema["$defs"] as? [String: [String: Any]])

    func resolve(_ node: [String: Any]) throws -> [String: Any] {
        guard let ref = node["$ref"] as? String else { return node }
        let name = try #require(ref.split(separator: "/").last.map(String.init))
        return try resolve(try #require(defs[name], "missing \(ref)"))
    }
    func keys(_ node: [String: Any]) -> Set<String> {
        Set((node["properties"] as? [String: Any])?.keys.map { $0 } ?? [])
    }
    func enumValues(_ node: Any?) -> Set<String> {
        Set(((node as? [String: Any])?["enum"] as? [Any])?.compactMap { $0 as? String } ?? [])
    }

    #expect(keys(schema) == PipelineImportDecoder.rootKeys)
    #expect(schema["additionalProperties"] as? Bool == false)

    let source = try #require(defs["source"])
    #expect(keys(source) == PipelineImportDecoder.sourceKeys)
    #expect(enumValues((source["properties"] as? [String: Any])?["kind"])
        == Set(PipelineImportSource.Kind.allCases.map(\.rawValue)))

    #expect(keys(try #require(defs["match"])) == PipelineImportDecoder.matchKeys)

    let salary = try #require(defs["salary"])
    #expect(keys(salary) == PipelineImportDecoder.salaryKeys)
    #expect(enumValues((salary["properties"] as? [String: Any])?["currency"]) == Set(Currency.allCases.map(\.rawValue)))

    let items = try #require((schema["properties"] as? [String: Any])?["items"] as? [String: Any])
    let branches = try #require((items["items"] as? [String: Any])?["oneOf"] as? [[String: Any]])
    var seen: [PipelineImportItemType] = []
    for branch in try branches.map(resolve) {
        let typeName = try #require(((branch["properties"] as? [String: Any])?["type"] as? [String: Any])?["const"] as? String)
        let type = try #require(PipelineImportItemType(rawValue: typeName), "schema has unknown type \(typeName)")
        seen.append(type)
        #expect(keys(branch) == PipelineImportDecoder.itemKeys(for: type), "fields differ for \(typeName)")
        #expect(branch["additionalProperties"] as? Bool == false, "\(typeName) allows extra fields")
    }
    #expect(Set(seen) == Set(PipelineImportItemType.allCases))
    #expect(seen.count == PipelineImportItemType.allCases.count)
}

/// Checks saved assistant replies: PIPELINE_IMPORT_OUTPUTS=<folder of .txt replies> swift test --filter PipelineImportSkill
@Test(.enabled(if: ProcessInfo.processInfo.environment["PIPELINE_IMPORT_OUTPUTS"] != nil))
func savedAssistantRepliesDecode() throws {
    let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["PIPELINE_IMPORT_OUTPUTS"]))
    let replies = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "txt" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    #expect(!replies.isEmpty)
    for reply in replies {
        let problem = decodeOrDescribe(try String(contentsOf: reply, encoding: .utf8))
        #expect(problem == nil, "\(reply.lastPathComponent): \(problem ?? "")")
    }
}
