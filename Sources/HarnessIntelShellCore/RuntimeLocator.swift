import Foundation

public struct HarnessRuntimeLaunchSpec: Sendable {
    public let executable: URL
    public let entry: URL
    public let arguments: [String]
    public let root: URL
    public let version: String?

    public init(executable: URL, entry: URL, arguments: [String], root: URL, version: String?) {
        self.executable = executable
        self.entry = entry
        self.arguments = arguments
        self.root = root
        self.version = version
    }
}

public enum HarnessRuntimeLocator {
    public static func runtimeEntry(in root: URL, fileManager: FileManager = .default) -> URL? {
        let candidates = [
            root.appendingPathComponent("dsh/lib/bin.js"),
            root.appendingPathComponent("dsh/node_modules/@deepseek-ai/dsh/lib/bin.js"),
        ]
        return candidates.first { fileManager.fileExists(atPath: $0.path) }
    }

    public static func version(in root: URL, fileManager: FileManager = .default) -> String? {
        let manifests = [
            root.appendingPathComponent("dsh/package.json"),
            root.appendingPathComponent("dsh/node_modules/@deepseek-ai/dsh/package.json"),
        ]
        for manifest in manifests {
            guard let data = try? Data(contentsOf: manifest),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let value = object["version"] as? String else { continue }
            return value
        }
        return nil
    }

    public static func activeUpdateRoot(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                       fileManager: FileManager = .default) -> URL? {
        let active = home
            .appendingPathComponent("Library/Application Support/DeepSeek Harness/runtime-updates/active", isDirectory: true)
            .resolvingSymlinksInPath()
        guard fileManager.fileExists(atPath: active.appendingPathComponent("node").path),
              runtimeEntry(in: active, fileManager: fileManager) != nil else { return nil }
        return active
    }

    public static func launchSpec(bundleResourceURL: URL?,
                                  home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                  environment: [String: String] = ProcessInfo.processInfo.environment,
                                  fileManager: FileManager = .default) -> HarnessRuntimeLaunchSpec? {
        var roots: [URL] = []
        if let active = activeUpdateRoot(home: home, fileManager: fileManager) { roots.append(active) }
        if let bundled = bundleResourceURL?.appendingPathComponent("Runtime", isDirectory: true) {
            roots.append(bundled)
        }

        for root in roots {
            let node = root.appendingPathComponent("node")
            guard fileManager.isExecutableFile(atPath: node.path),
                  let entry = runtimeEntry(in: root, fileManager: fileManager) else { continue }
            let args = [entry.path, "web", "--host", "127.0.0.1", "--port", "0", "--no-open"]
            return HarnessRuntimeLaunchSpec(
                executable: node,
                entry: entry,
                arguments: args,
                root: root,
                version: version(in: root, fileManager: fileManager)
            )
        }
        return nil
    }
}
