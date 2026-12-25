import Foundation
import PipelineMCPCore

// Claude starts this over stdio. Stdout carries only MCP messages; anything else goes to stderr.
let executable = Bundle.main.executablePath ?? CommandLine.arguments[0]
let app = PipelineBridgeSocket.enclosingApp(executablePath: executable)
let version = app.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String } ?? "dev"

/// Opens the copy of Pipeline this helper ships in, hidden, so its socket is the one the helper looks for.
func openPipelineInBackground() {
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g"] + (app.map { [$0.path] } ?? ["-b", "io.github.digitaltracer.pipeline"])
    do {
        try open.run()
        open.waitUntilExit()
    } catch {
        FileHandle.standardError.write(Data("pipeline-mcp: couldn't open Pipeline: \(error.localizedDescription)\n".utf8))
    }
}

let bridge = PipelineBridgeClient(socket: PipelineBridgeSocket.forHelper(), launchApp: openPipelineInBackground)
let server = PipelineMCPServer(bridge: bridge, version: version)

while let line = readLine(strippingNewline: true) {
    guard !line.trimmingCharacters(in: .whitespaces).isEmpty, let reply = server.handle(line) else { continue }
    FileHandle.standardOutput.write(Data((reply + "\n").utf8))
}
