import Foundation
import XCTest
@testable import PipelineMCPCore

final class ClaudeDesktopExtensionTests: XCTestCase {
    func testArchiveUnzipsWithAnExecutableLauncherAndAManifest() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(ClaudeDesktopExtension.fileName)
        let helper = "/Applications/Pipe'line.app/Contents/Helpers/pipeline-mcp"
        try ClaudeDesktopExtension.archive(helperPath: helper, appVersion: "0.9", appBuild: "2612022207", icon: Data([1, 2, 3]))
            .write(to: file)

        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-q", file.path, "-d", folder.appendingPathComponent("out").path]
        try unzip.run()
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0)

        let out = folder.appendingPathComponent("out")
        let launcher = out.appendingPathComponent("server/launch")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: launcher.path))
        XCTAssertTrue(try String(contentsOf: launcher, encoding: .utf8).contains("exec '/Applications/Pipe'\\''line.app/Contents/Helpers/pipeline-mcp' \"$@\""))

        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: out.appendingPathComponent("manifest.json"))) as? [String: Any])
        XCTAssertEqual(manifest["name"] as? String, "pipeline")
        XCTAssertEqual(manifest["version"] as? String, "0.9.2612022207")
        XCTAssertEqual(manifest["icon"] as? String, "icon.png")
        let server = try XCTUnwrap(manifest["server"] as? [String: Any])
        XCTAssertEqual(server["entry_point"] as? String, "server/launch")
        XCTAssertEqual((manifest["tools"] as? [[String: Any]])?.count, PipelineTools.all.count)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("icon.png")), Data([1, 2, 3]))
    }

    func testLauncherRunsTheHelperAndExplainsAMissingOne() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let helper = folder.appendingPathComponent("fake helper")
        try "#!/bin/sh\necho \"ran $1\"\n".write(to: helper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)

        func run(_ helperPath: String) throws -> (Int32, String) {
            let script = folder.appendingPathComponent("launch")
            try ClaudeDesktopExtension.launcher(helperPath: helperPath).write(to: script, atomically: true, encoding: .utf8)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [script.path, "x"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
        XCTAssertEqual(try run(helper.path).1, "ran x\n")
        let missing = try run(folder.appendingPathComponent("gone").path)
        XCTAssertEqual(missing.0, 1)
        XCTAssertTrue(missing.1.contains("Install it again"))
    }

    func testVersionGrowsWithEveryBuild() {
        XCTAssertEqual(ClaudeDesktopExtension.version(appVersion: "0.6", appBuild: "2503"), "0.6.2503")
        XCTAssertEqual(ClaudeDesktopExtension.version(appVersion: "1.2.3", appBuild: "7"), "1.2.7")
        XCTAssertEqual(ClaudeDesktopExtension.version(appVersion: "dev", appBuild: ""), "0.0.0")
    }

    func testCRCMatchesTheKnownValue() {
        XCTAssertEqual(ZipWriter.crc32(Data("123456789".utf8)), 0xCBF4_3926)
    }
}
