import CryptoKit
import Darwin
import Foundation

public struct HarnessRuntimeUpdateManifest: Codable, Sendable, Equatable {
    public let version: String
    public let url: URL
    public let sha256: String?
    /// Optional base64 Ed25519 signature over `signingPayload`.
    public let signature: String?

    public init(version: String, url: URL, sha256: String? = nil, signature: String? = nil) {
        self.version = version
        self.url = url
        self.sha256 = sha256
        self.signature = signature
    }

    /// Canonical byte string signed by the runtime update publisher.
    public var signingPayload: Data {
        let normalizedSHA = sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return Data("dsh-runtime-update-v1\n\(version)\n\(url.absoluteString)\n\(normalizedSHA)\n".utf8)
    }
}

public enum HarnessRuntimeUpdateResult: Sendable {
    case unavailable
    case upToDate(version: String?)
    case installed(version: String, root: URL)
}

public struct HarnessRuntimeRollbackRecord: Codable, Equatable, Sendable {
    public let installedVersion: String
    public let previousTarget: String?
    public let installedAt: Date

    public init(installedVersion: String, previousTarget: String?, installedAt: Date = Date()) {
        self.installedVersion = installedVersion
        self.previousTarget = previousTarget
        self.installedAt = installedAt
    }
}

public enum HarnessRuntimeUpdateState {
    public static func updatesDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/DeepSeek Harness/runtime-updates", isDirectory: true)
    }

    public static func rollbackRecordURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        updatesDirectory(home: home).appendingPathComponent("pending-rollback.json")
    }

    public static func loadPendingRollback(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                           fileManager: FileManager = .default) -> HarnessRuntimeRollbackRecord? {
        let url = rollbackRecordURL(home: home)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(HarnessRuntimeRollbackRecord.self, from: data)
    }

    /// Called after the Host has successfully exposed its loopback URL. Only clears the
    /// pending record when `active` still points at the newly installed version.
    @discardableResult
    public static func confirmHealthy(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                      fileManager: FileManager = .default) -> Bool {
        let recordURL = rollbackRecordURL(home: home)
        guard let data = try? Data(contentsOf: recordURL),
              let record = try? JSONDecoder().decode(HarnessRuntimeRollbackRecord.self, from: data) else {
            return false
        }
        let active = updatesDirectory(home: home).appendingPathComponent("active")
        let target = try? fileManager.destinationOfSymbolicLink(atPath: active.path)
        guard target?.hasSuffix("/\(record.installedVersion)") == true else { return false }
        try? fileManager.removeItem(at: recordURL)
        return true
    }

    /// Reverts `active` to the previously active runtime (or removes it so the bundled
    /// runtime is used) when a freshly installed runtime never became healthy.
    @discardableResult
    public static func rollbackIfPending(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                         fileManager: FileManager = .default) -> HarnessRuntimeRollbackRecord? {
        let recordURL = rollbackRecordURL(home: home)
        guard let data = try? Data(contentsOf: recordURL),
              let record = try? JSONDecoder().decode(HarnessRuntimeRollbackRecord.self, from: data) else {
            return nil
        }
        let updates = updatesDirectory(home: home)
        let active = updates.appendingPathComponent("active")
        let currentTarget = try? fileManager.destinationOfSymbolicLink(atPath: active.path)
        guard currentTarget?.hasSuffix("/\(record.installedVersion)") == true else {
            // The pending update was already replaced or manually removed; discard stale state.
            try? fileManager.removeItem(at: recordURL)
            return nil
        }

        try? fileManager.removeItem(at: active)
        if let previous = record.previousTarget, !previous.isEmpty,
           fileManager.fileExists(atPath: previous) {
            try? fileManager.createSymbolicLink(at: active, withDestinationURL: URL(fileURLWithPath: previous))
        }
        try? fileManager.removeItem(at: recordURL)
        return record
    }

    public static func clearPendingRollback(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                            fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: rollbackRecordURL(home: home))
    }
}

public enum HarnessRuntimeUpdateBackgroundPolicy {
    public static let defaultInterval: TimeInterval = 6 * 60 * 60
    public static let defaultInitialDelay: TimeInterval = 30

    public static func interval(environment: [String: String] = ProcessInfo.processInfo.environment) -> TimeInterval {
        seconds(from: environment["DSH_RUNTIME_UPDATE_INTERVAL"],
                defaultValue: defaultInterval,
                minimum: 60,
                maximum: 7 * 24 * 60 * 60)
    }

    public static func initialDelay(environment: [String: String] = ProcessInfo.processInfo.environment) -> TimeInterval {
        seconds(from: environment["DSH_RUNTIME_UPDATE_INITIAL_DELAY"],
                defaultValue: defaultInitialDelay,
                minimum: 0,
                maximum: 60 * 60)
    }

    private static func seconds(from raw: String?, defaultValue: TimeInterval,
                                minimum: TimeInterval, maximum: TimeInterval) -> TimeInterval {
        guard let raw, let value = TimeInterval(raw), value.isFinite else { return defaultValue }
        return min(max(value, minimum), maximum)
    }
}

public enum HarnessRuntimeUpdater {
    /// Fetches the manifest, verifies its optional Ed25519 signature, and returns it only
    /// when it advertises a newer version. Does not download or install the archive.
    public static func availableUpdate(manifestURL: URL?,
                                       currentVersion: String?,
                                       signaturePublicKeyBase64: String? = nil) async throws -> HarnessRuntimeUpdateManifest? {
        guard let manifestURL else { return nil }
        let data = try await loadData(from: manifestURL, kind: "更新清单")
        let manifest = try JSONDecoder().decode(HarnessRuntimeUpdateManifest.self, from: data)
        try verifySignature(of: manifest, publicKeyBase64: signaturePublicKeyBase64)
        guard isNewer(manifest.version, than: currentVersion) else { return nil }
        return manifest
    }

    public static func checkAndInstall(manifestURL: URL?,
                                       currentVersion: String?,
                                       signaturePublicKeyBase64: String? = nil,
                                       home: URL = FileManager.default.homeDirectoryForCurrentUser,
                                       fileManager: FileManager = .default) async throws -> HarnessRuntimeUpdateResult {
        guard let manifestURL else { return .unavailable }
        let data = try await loadData(from: manifestURL, kind: "更新清单")
        let manifest = try JSONDecoder().decode(HarnessRuntimeUpdateManifest.self, from: data)
        try verifySignature(of: manifest, publicKeyBase64: signaturePublicKeyBase64)
        guard isNewer(manifest.version, than: currentVersion) else {
            return .upToDate(version: currentVersion)
        }
        guard !manifest.version.isEmpty,
              manifest.version != ".",
              manifest.version != "..",
              !manifest.version.contains("/") else {
            throw failure(4, "更新清单中的版本号不合法：\(manifest.version)")
        }

        let archiveURL: URL
        if manifest.url.isFileURL {
            archiveURL = manifest.url
        } else {
            let (downloaded, response) = try await URLSession.shared.download(from: manifest.url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw failure(http.statusCode, "runtime 下载失败（HTTP \(http.statusCode)）")
            }
            archiveURL = downloaded
        }
        if let expected = manifest.sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !expected.isEmpty {
            let archiveData = try Data(contentsOf: archiveURL, options: .mappedIfSafe)
            let digest = SHA256.hash(data: archiveData).map { String(format: "%02x", $0) }.joined()
            guard digest == expected else {
                throw failure(2, "runtime 校验失败：SHA-256 不匹配")
            }
        }

        let updates = HarnessRuntimeUpdateState.updatesDirectory(home: home)
        try fileManager.createDirectory(at: updates, withIntermediateDirectories: true)
        let work = updates.appendingPathComponent(".download-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: work) }
        try runDittoExtract(archiveURL: archiveURL, destination: work)
        guard let extracted = findRuntimeRoot(in: work, fileManager: fileManager) else {
            throw failure(3, "更新包中没有找到 node 和 dsh runtime")
        }
        let destination = updates.appendingPathComponent(manifest.version, isDirectory: true)
        try? fileManager.removeItem(at: destination)
        try fileManager.copyItem(at: extracted, to: destination)

        // Preflight before switching active so a bad package never becomes the default.
        do {
            try await preflightRuntime(in: destination, fileManager: fileManager)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }

        let active = updates.appendingPathComponent("active")
        var previousTarget = try? fileManager.destinationOfSymbolicLink(atPath: active.path)
        if let previous = previousTarget, !previous.hasPrefix("/") {
            previousTarget = updates.appendingPathComponent(previous).path
        }
        let record = HarnessRuntimeRollbackRecord(installedVersion: manifest.version,
                                                   previousTarget: previousTarget)
        let recordURL = HarnessRuntimeUpdateState.rollbackRecordURL(home: home)
        do {
            try JSONEncoder().encode(record).write(to: recordURL, options: .atomic)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw failure(5, "无法写入 runtime 回滚记录：\(error.localizedDescription)")
        }

        let temporaryActive = updates.appendingPathComponent(".active-\(UUID().uuidString)")
        do {
            try fileManager.createSymbolicLink(at: temporaryActive, withDestinationURL: destination)
            if rename(temporaryActive.path, active.path) != 0 {
                throw failure(6, "无法切换 active runtime：\(String(cString: strerror(errno)))")
            }
        } catch {
            try? fileManager.removeItem(at: temporaryActive)
            try? fileManager.removeItem(at: recordURL)
            try? fileManager.removeItem(at: destination)
            throw error
        }
        return .installed(version: manifest.version, root: destination)
    }

    private static func loadData(from url: URL, kind: String) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        let (downloaded, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw failure(http.statusCode, "\(kind)请求失败（HTTP \(http.statusCode)）")
        }
        return downloaded
    }

    private static func verifySignature(of manifest: HarnessRuntimeUpdateManifest,
                                        publicKeyBase64: String?) throws {
        guard let publicKeyBase64, !publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        guard let keyData = Data(base64Encoded: publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw failure(7, "runtime 更新公钥格式无效（需要 base64 Ed25519 公钥）")
        }
        let key: Curve25519.Signing.PublicKey
        do {
            key = try Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        } catch {
            throw failure(7, "runtime 更新公钥无效：\(error.localizedDescription)")
        }
        guard let signatureText = manifest.signature?.trimmingCharacters(in: .whitespacesAndNewlines),
              !signatureText.isEmpty, let signature = Data(base64Encoded: signatureText) else {
            throw failure(8, "runtime 更新清单缺少有效的 signature")
        }
        guard key.isValidSignature(signature, for: manifest.signingPayload) else {
            throw failure(8, "runtime 更新清单签名校验失败")
        }
    }

    private static func preflightRuntime(in root: URL, fileManager: FileManager) async throws {
        let node = root.appendingPathComponent("node")
        guard let entry = HarnessRuntimeLocator.runtimeEntry(in: root, fileManager: fileManager),
              fileManager.isExecutableFile(atPath: node.path) else {
            throw failure(9, "runtime 预检失败：缺少可执行 node 或 dsh 入口")
        }
        try await Task.detached(priority: .utility) {
            try runPreflightSync(node: node, entry: entry, root: root)
        }.value
    }

    private static func runPreflightSync(node: URL, entry: URL, root: URL) throws {
        let fileManager = FileManager.default
        let probeHome = fileManager.temporaryDirectory
            .appendingPathComponent("harness-runtime-preflight-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: probeHome, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: probeHome) }

        let process = Process()
        process.executableURL = node
        process.arguments = [entry.path, "--version"]
        process.currentDirectoryURL = root
        var environment = ProcessInfo.processInfo.environment
        environment["HOME"] = probeHome.path
        environment["DSH_HOME"] = probeHome.appendingPathComponent(".dsh").path
        environment["DSH_TELEMETRY_DISABLED"] = "1"
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw failure(10, "runtime 预检失败：无法执行 node（\(error.localizedDescription)）")
        }
        let deadline = Date().addingTimeInterval(20)
        while process.isRunning && Date() < deadline {
            usleep(50_000)
        }
        if process.isRunning {
            process.terminate()
            usleep(300_000)
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
            throw failure(11, "runtime 预检超时：dsh --version 未在 20 秒内结束")
        }
        guard process.terminationStatus == 0 else {
            throw failure(11, "runtime 预检失败：dsh --version 退出状态码 \(process.terminationStatus)")
        }
    }

    private static func isNewer(_ candidate: String, than current: String?) -> Bool {
        guard let current else { return true }
        let lhs = candidate.split(separator: ".").map { Int($0.filter { $0.isNumber }) ?? 0 }
        let rhs = current.split(separator: ".").map { Int($0.filter { $0.isNumber }) ?? 0 }
        for index in 0..<max(lhs.count, rhs.count) {
            let a = index < lhs.count ? lhs[index] : 0
            let b = index < rhs.count ? rhs[index] : 0
            if a != b { return a > b }
        }
        return candidate != current
    }

    private static func runDittoExtract(archiveURL: URL, destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archiveURL.path, destination.path]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "ditto 解压失败"
            throw failure(Int(process.terminationStatus), message)
        }
    }

    private static func findRuntimeRoot(in directory: URL, fileManager: FileManager) -> URL? {
        let candidates = [
            directory,
            directory.appendingPathComponent("Runtime"),
            directory.appendingPathComponent("DeepSeek Harness.app/Contents/Resources/Runtime"),
        ]
        return candidates.first { fileManager.isExecutableFile(atPath: $0.appendingPathComponent("node").path)
            && HarnessRuntimeLocator.runtimeEntry(in: $0, fileManager: fileManager) != nil }
    }

    private static func failure(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "HarnessRuntimeUpdater", code: code, userInfo: [
            NSLocalizedDescriptionKey: message
        ])
    }
}
