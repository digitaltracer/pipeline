import Foundation
import XCTest
@testable import PipelineMCPCore

private final class FakeBridge: BridgeTransport {
    var calls: [(method: String, params: [String: Any]?)] = []
    var reply: BridgeReply = .result([String: Any]())
    var error: Error?

    func call(method: String, params: [String: Any]?) throws -> BridgeReply {
        calls.append((method, params))
        if let error { throw error }
        return reply
    }
}

final class PipelineMCPServerTests: XCTestCase {
    private func send(_ server: PipelineMCPServer, _ message: [String: Any]) throws -> [String: Any] {
        let line = String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self)
        let reply = try XCTUnwrap(server.handle(line))
        XCTAssertFalse(reply.contains("\n"), "stdio messages must fit on one line")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
    }

    private func request(_ id: Int, _ method: String, _ params: [String: Any] = [:]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
    }

    func testLegacyHandshakeAgreesOnAVersionBothSpeak() throws {
        let server = PipelineMCPServer(bridge: FakeBridge())

        let known = try send(server, request(1, "initialize", ["protocolVersion": "2025-06-18", "capabilities": [:]]))
        XCTAssertEqual((known["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")

        let unknown = try send(server, request(2, "initialize", ["protocolVersion": "2031-01-01", "capabilities": [:]]))
        let result = try XCTUnwrap(unknown["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, PipelineMCPServer.legacyVersions[0])
        XCTAssertEqual((result["serverInfo"] as? [String: Any])?["name"] as? String, "pipeline")
        XCTAssertNotNil((result["capabilities"] as? [String: Any])?["tools"])
        XCTAssertNotNil((result["capabilities"] as? [String: Any])?["prompts"])
        let instructions = try XCTUnwrap(result["instructions"] as? String)
        XCTAssertTrue(instructions.contains("2026-12-11T15:00"))
        XCTAssertTrue(instructions.contains("Nothing can be deleted"))
    }

    func testStatelessRequestsCarryTheirVersion() throws {
        let server = PipelineMCPServer(bridge: FakeBridge())
        let meta = ["_meta": ["io.modelcontextprotocol/protocolVersion": "2026-07-28"]]

        let discover = try XCTUnwrap(try send(server, request(1, "server/discover", meta))["result"] as? [String: Any])
        XCTAssertEqual(discover["supportedVersions"] as? [String], PipelineMCPServer.supportedVersions)
        XCTAssertEqual(discover["resultType"] as? String, "complete")

        let refused = try send(server, request(2, "tools/list", ["_meta": ["io.modelcontextprotocol/protocolVersion": "1999-01-01"]]))
        XCTAssertEqual((refused["error"] as? [String: Any])?["code"] as? Int, -32022)
    }

    func testNotificationsAndStrayResponsesGetNoReply() {
        let server = PipelineMCPServer(bridge: FakeBridge())
        XCTAssertNil(server.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        XCTAssertNil(server.handle(#"{"jsonrpc":"2.0","id":3,"result":{}}"#))
    }

    func testMalformedInputIsAnErrorNotACrash() throws {
        let server = PipelineMCPServer(bridge: FakeBridge())
        let garbage = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(XCTUnwrap(server.handle("{nope")).utf8)) as? [String: Any])
        XCTAssertEqual((garbage["error"] as? [String: Any])?["code"] as? Int, -32700)
        XCTAssertEqual((try send(server, request(1, "resources/list"))["error"] as? [String: Any])?["code"] as? Int, -32601)
        XCTAssertEqual((try send(server, request(2, "tools/call", ["name": "delete_everything"]))["error"] as? [String: Any])?["code"] as? Int, -32602)
        XCTAssertEqual((try send(server, request(3, "prompts/get", ["name": "nope"]))["error"] as? [String: Any])?["code"] as? Int, -32602)
    }

    func testEveryToolHasAnObjectSchemaAndAKnownMethod() throws {
        let server = PipelineMCPServer(bridge: FakeBridge())
        let tools = try XCTUnwrap((try send(server, request(1, "tools/list"))["result"] as? [String: Any])?["tools"] as? [[String: Any]])

        XCTAssertEqual(Set(tools.compactMap { $0["name"] as? String }), [
            "pipeline_overview", "find_applications", "get_application", "find_contacts", "preview_import", "submit_import",
        ])
        for tool in tools {
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            XCTAssertEqual(schema["type"] as? String, "object")
            XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
            let annotations = try XCTUnwrap(tool["annotations"] as? [String: Any])
            XCTAssertEqual(annotations["destructiveHint"] as? Bool, false)
            XCTAssertEqual(annotations["openWorldHint"] as? Bool, false)
        }
        let writes = tools.filter { ($0["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == false }
        XCTAssertEqual(writes.compactMap { $0["name"] as? String }, ["submit_import"])
        let submit = try XCTUnwrap(tools.first { $0["name"] as? String == "submit_import" })
        XCTAssertTrue((submit["description"] as? String ?? "").contains("find_applications before sending a status or interview item"))
        XCTAssertEqual((submit["inputSchema"] as? [String: Any])?["required"] as? [String], ["pipelineImport", "source", "items"])
    }

    func testImportSchemaHasOneVariantPerItemType() throws {
        let items = try XCTUnwrap((PipelineImportSchema.document["properties"] as? [String: Any])?["items"] as? [String: Any])
        let variants = try XCTUnwrap((items["items"] as? [String: Any])?["anyOf"] as? [[String: Any]])
        let types = variants.compactMap { (($0["properties"] as? [String: Any])?["type"] as? [String: Any])?["const"] as? String }
        XCTAssertEqual(types, PipelineImportSchema.typeOrder)
        for variant in variants {
            XCTAssertEqual(variant["additionalProperties"] as? Bool, false)
            let required = try XCTUnwrap(variant["required"] as? [String])
            let properties = try XCTUnwrap(variant["properties"] as? [String: Any])
            XCTAssertTrue(required.allSatisfy { properties[$0] != nil }, "\(required) not all in \(properties.keys.sorted())")
        }
        // The schema must survive the trip to the client as JSON.
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: PipelineImportSchema.document))
    }

    func testPromptsAreListedAndFilledIn() throws {
        let server = PipelineMCPServer(bridge: FakeBridge())
        let prompts = try XCTUnwrap((try send(server, request(1, "prompts/list"))["result"] as? [String: Any])?["prompts"] as? [[String: Any]])
        XCTAssertEqual(prompts.compactMap { $0["name"] as? String }, ["check-inbox", "add-this-job", "catch-up"])

        let inbox = try XCTUnwrap(try send(server, request(2, "prompts/get", ["name": "check-inbox", "arguments": ["since": "2026-12-01"]]))["result"] as? [String: Any])
        let messages = try XCTUnwrap(inbox["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.first?["role"] as? String, "user")
        let text = try XCTUnwrap((messages.first?["content"] as? [String: Any])?["text"] as? String)
        XCTAssertTrue(text.contains("since 2026-12-01"))
        XCTAssertTrue(text.contains("submit_import"))

        let job = try XCTUnwrap(try send(server, request(3, "prompts/get", ["name": "add-this-job"]))["result"] as? [String: Any])
        let jobText = try XCTUnwrap(((job["messages"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["text"] as? String)
        XCTAssertTrue(jobText.contains("open in my browser"))
    }

    func testToolCallsPassArgumentsAndReturnStructuredResults() throws {
        let bridge = FakeBridge()
        bridge.reply = .result(["items": [["id": "a1", "company": "Acme"]]])
        let server = PipelineMCPServer(bridge: bridge)

        let reply = try send(server, request(1, "tools/call", ["name": "find_applications", "arguments": ["company": "Acme"]]))

        XCTAssertEqual(bridge.calls.first?.method, "applications.find")
        XCTAssertEqual(bridge.calls.first?.params?["company"] as? String, "Acme")
        let result = try XCTUnwrap(reply["result"] as? [String: Any])
        XCTAssertNil(result["isError"])
        XCTAssertNotNil((result["structuredContent"] as? [String: Any])?["items"])
        let text = try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertTrue(text.contains("Acme"))
    }

    func testAnImportGoesThroughWhole() throws {
        let bridge = FakeBridge()
        let server = PipelineMCPServer(bridge: bridge)
        let document: [String: Any] = [
            "pipelineImport": 1,
            "source": ["kind": "email", "ref": "m1"],
            "items": [["type": "task", "match": ["company": "Acme"], "title": "Send portfolio"]],
        ]

        _ = try send(server, request(1, "tools/call", ["name": "submit_import", "arguments": document]))

        XCTAssertEqual(bridge.calls.first?.method, "import.submit")
        XCTAssertEqual(bridge.calls.first?.params?["pipelineImport"] as? Int, 1)
        XCTAssertEqual((bridge.calls.first?.params?["items"] as? [[String: Any]])?.first?["title"] as? String, "Send portfolio")
    }

    func testAppErrorsComeBackToClaudeAsToolErrors() throws {
        let bridge = FakeBridge()
        bridge.reply = .failure(code: "locked", message: "Pipeline is locked. Unlock it on this Mac first.")
        let server = PipelineMCPServer(bridge: bridge)

        let locked = try XCTUnwrap(try send(server, request(1, "tools/call", ["name": "pipeline_overview", "arguments": [:]]))["result"] as? [String: Any])
        XCTAssertEqual(locked["isError"] as? Bool, true)
        XCTAssertEqual((locked["content"] as? [[String: Any]])?.first?["text"] as? String, "Pipeline is locked. Unlock it on this Mac first.")
        XCTAssertNil(bridge.calls.first?.params, "Empty arguments send no params")

        bridge.reply = .failure(code: "failed", message: "Couldn't save.")
        let failed = try XCTUnwrap(try send(server, request(2, "tools/call", ["name": "pipeline_overview"]))["result"] as? [String: Any])
        XCTAssertEqual((failed["content"] as? [[String: Any]])?.first?["text"] as? String, "Couldn't save. (failed)")

        bridge.error = BridgeClientError.unavailable
        let down = try XCTUnwrap(try send(server, request(3, "tools/call", ["name": "pipeline_overview"]))["result"] as? [String: Any])
        XCTAssertEqual(down["isError"] as? Bool, true)
        let text = try XCTUnwrap((down["content"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertTrue(text.contains("Connect to Claude"))
    }
}

final class PipelineBridgeSocketTests: XCTestCase {
    func testFindsTheAppItShipsIn() {
        XCTAssertEqual(
            PipelineBridgeSocket.enclosingApp(executablePath: "/Applications/Pipeline.app/Contents/Helpers/pipeline-mcp")?.path,
            "/Applications/Pipeline.app"
        )
        XCTAssertNil(PipelineBridgeSocket.enclosingApp(executablePath: "/usr/local/bin/pipeline-mcp"))
        XCTAssertEqual(
            PipelineBridgeSocket.forHelper(environment: [PipelineBridgeSocket.environmentKey: "/tmp/x.sock"]).path,
            "/tmp/x.sock"
        )
    }

    func testEachCopyOfTheAppHasItsOwnSocketAndItsHelperFindsIt() {
        let release = "/Applications/Pipeline.app"
        let debug = "/Users/me/Library/Developer/Xcode/DerivedData/Pipeline-abc/Build/Products/Debug/Pipeline.app"
        let directory = "/Users/me/Library/Group Containers/\(PipelineBridgeSocket.appGroupID)"

        XCTAssertNotEqual(PipelineBridgeSocket.fileName(forAppAt: release), PipelineBridgeSocket.fileName(forAppAt: debug))
        XCTAssertEqual(PipelineBridgeSocket.fileName(forAppAt: release), PipelineBridgeSocket.fileName(forAppAt: release + "/"))

        let app = PipelineBridgeSocket(directory: directory, fileName: PipelineBridgeSocket.fileName(forAppAt: debug))
        let helper = PipelineBridgeSocket.forHelper(environment: [:], executablePath: debug + "/Contents/Helpers/pipeline-mcp", directory: directory)
        XCTAssertEqual(helper, app)
        XCTAssertTrue(helper.fitsInAddress)
        XCTAssertLessThan(helper.path.utf8.count, 104, "Unix socket paths are capped at 104 bytes")
    }

    func testALongUsernameStillFitsBecauseTheSocketIsReachedByName() {
        let home = "/Users/" + String(repeating: "a", count: 40)
        let socket = PipelineBridgeSocket(
            directory: home + "/Library/Group Containers/\(PipelineBridgeSocket.appGroupID)",
            fileName: PipelineBridgeSocket.fileName(forAppAt: "/Applications/Pipeline.app")
        )
        XCTAssertGreaterThan(socket.path.utf8.count, PipelineBridgeSocket.maximumAddressBytes)
        XCTAssertFalse(socket.fitsInAddress)
        XCTAssertLessThan(socket.fileName.utf8.count, 104)
    }

    func testAMissingAppIsReportedAfterTryingToOpenIt() {
        var launched = 0
        let socket = PipelineBridgeSocket(path: NSTemporaryDirectory() + "pipeline-missing-\(UUID().uuidString.prefix(8)).sock")
        let client = PipelineBridgeClient(socket: socket, launchApp: { launched += 1 }, launchWait: 0.3)

        XCTAssertThrowsError(try client.call(method: "status", params: nil)) { error in
            XCTAssertEqual(error.localizedDescription, BridgeClientError.unavailable.localizedDescription)
        }
        XCTAssertEqual(launched, 1)
    }

    /// The helper and a socket server together, in a folder whose path is too long for a socket address.
    func testRequestsCrossARealSocketEvenFromALongFolder() async throws {
        var directory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        while directory.path.utf8.count < 120 {
            directory.appendPathComponent("long-folder-\(UUID().uuidString.prefix(6))", isDirectory: true)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let socket = PipelineBridgeSocket(directory: directory.path, fileName: "mcp-test.sock")
        XCTAssertFalse(socket.fitsInAddress)

        let server = PipelineBridgeSocketServer(socket: socket) { line in
            let request = (try? JSONSerialization.jsonObject(with: line) as? [String: Any]) ?? [:]
            let reply: [String: Any] = ["id": request["id"] ?? 0, "result": ["echo": request["method"] ?? ""]]
            return (try? JSONSerialization.data(withJSONObject: reply)) ?? Data()
        }
        try server.start()
        defer { server.stop() }

        var info = stat()
        XCTAssertEqual(stat(socket.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o600, "Only the owner may reach the socket")

        let lines = try await Task.detached { () -> [String] in
            let mcp = PipelineMCPServer(bridge: PipelineBridgeClient(socket: socket))
            let first = #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"pipeline_overview"}}"#
            let second = #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"find_contacts","arguments":{"query":"Priya"}}}"#
            return [try XCTUnwrap(mcp.handle(first)), try XCTUnwrap(mcp.handle(second))]
        }.value

        for (line, method) in zip(lines, ["overview", "contacts.find"]) {
            let reply = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            let structured = (reply["result"] as? [String: Any])?["structuredContent"] as? [String: Any]
            XCTAssertEqual(structured?["echo"] as? String, method)
        }
    }
}
