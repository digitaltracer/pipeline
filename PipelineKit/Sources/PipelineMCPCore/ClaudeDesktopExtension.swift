import Foundation

/// The `.mcpb` Claude Desktop installs with one click: a manifest and a launcher that runs the helper inside Pipeline.app,
/// so the helper keeps its signature and finds the copy of Pipeline it ships in.
public enum ClaudeDesktopExtension {
    public static let fileName = "Pipeline.mcpb"
    static let launcherPath = "server/launch"
    static let iconPath = "icon.png"

    public static func archive(helperPath: String, appVersion: String, appBuild: String, icon: Data? = nil) -> Data {
        var files: [ZipWriter.File] = [
            .init(path: "manifest.json", data: manifestData(appVersion: appVersion, appBuild: appBuild, hasIcon: icon != nil), mode: 0o644),
            .init(path: launcherPath, data: Data(launcher(helperPath: helperPath).utf8), mode: 0o755),
        ]
        if let icon { files.append(.init(path: iconPath, data: icon, mode: 0o644)) }
        return ZipWriter.archive(files)
    }

    static func launcher(helperPath: String) -> String {
        let quoted = "'" + helperPath.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
            #!/bin/sh
            if [ ! -x \(quoted) ]; then
              echo "Pipeline isn't where it was when this extension was installed. Install it again from Pipeline's Settings › Claude." >&2
              exit 1
            fi
            exec \(quoted) "$@"

            """
    }

    /// Semver from the app's version and build, so every build installs as a newer extension.
    static func version(appVersion: String, appBuild: String) -> String {
        let parts = appVersion.split(separator: ".").compactMap { Int($0) }
        let major = parts.first ?? 0
        let minor = parts.count > 1 ? parts[1] : 0
        let build = Int(appBuild.filter(\.isNumber)) ?? 0
        return "\(major).\(minor).\(build)"
    }

    static func manifest(appVersion: String, appBuild: String, hasIcon: Bool) -> [String: Any] {
        var manifest: [String: Any] = [
            "manifest_version": "0.3",
            "name": "pipeline",
            "display_name": "Pipeline",
            "version": version(appVersion: appVersion, appBuild: appBuild),
            "description": "Read and update your Pipeline job tracker on this Mac.",
            "long_description": "Claude can read your applications, interviews, contacts and follow-ups, and send updates it finds in your email or on job pages. Status changes, interviews and offers wait for you to confirm in Pipeline. Nothing can be deleted.",
            "author": ["name": "Pipeline"],
            "server": [
                "type": "binary",
                "entry_point": launcherPath,
                "mcp_config": ["command": "${__dirname}/\(launcherPath)", "args": [String](), "env": [String: String]()],
            ],
            "tools": PipelineTools.all.map { ["name": $0.name, "description": $0.title] },
            "prompts_generated": true,
            "compatibility": ["platforms": ["darwin"]],
        ]
        if hasIcon { manifest["icon"] = iconPath }
        return manifest
    }

    static func manifestData(appVersion: String, appBuild: String, hasIcon: Bool) -> Data {
        let object = manifest(appVersion: appVersion, appBuild: appBuild, hasIcon: hasIcon)
        return (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }
}

/// A stored (uncompressed) zip that keeps Unix file modes, so the launcher stays executable.
enum ZipWriter {
    struct File {
        let path: String
        let data: Data
        let mode: UInt16
    }

    static func archive(_ files: [File]) -> Data {
        var output = Data()
        var central = Data()
        for file in files {
            let name = Data(file.path.utf8)
            let crc = crc32(file.data)
            let offset = UInt32(output.count)

            output.append(le32(0x0403_4b50))
            output.append(le16(20))
            output.append(le16(0x0800))
            output.append(le16(0))
            output.append(le16(0))
            output.append(le16(0x0021))
            output.append(le32(crc))
            output.append(le32(UInt32(file.data.count)))
            output.append(le32(UInt32(file.data.count)))
            output.append(le16(UInt16(name.count)))
            output.append(le16(0))
            output.append(name)
            output.append(file.data)

            central.append(le32(0x0201_4b50))
            central.append(le16(0x0314))
            central.append(le16(20))
            central.append(le16(0x0800))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0x0021))
            central.append(le32(crc))
            central.append(le32(UInt32(file.data.count)))
            central.append(le32(UInt32(file.data.count)))
            central.append(le16(UInt16(name.count)))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le32(UInt32(0o100000 | UInt32(file.mode)) << 16))
            central.append(le32(offset))
            central.append(name)
        }
        let centralOffset = UInt32(output.count)
        output.append(central)
        output.append(le32(0x0605_4b50))
        output.append(le16(0))
        output.append(le16(0))
        output.append(le16(UInt16(files.count)))
        output.append(le16(UInt16(files.count)))
        output.append(le32(UInt32(central.count)))
        output.append(le32(centralOffset))
        output.append(le16(0))
        return output
    }

    private static let table: [UInt32] = (0..<256).map { value in
        var crc = UInt32(value)
        for _ in 0..<8 { crc = crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 }
        return crc
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        return crc ^ 0xFFFF_FFFF
    }

    private static func le16(_ value: UInt16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private static func le32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
}
