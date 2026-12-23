import CryptoKit
import Foundation
import Testing
@testable import HarnessIntelShellCore

// MARK: - Helpers

private func makeTemporaryDirectory(_ prefix: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makeFakeApp(at app: URL, marker: String) throws {
    let fileManager = FileManager.default
    let runtime = app.appendingPathComponent("Contents/Resources/Runtime", isDirectory: true)
    let lib = runtime.appendingPathComponent("dsh/lib", isDirectory: true)
    try fileManager.createDirectory(at: lib, withIntermediateDirectories: true)
    let node = runtime.appendingPathComponent("node")
    let script = "#!/bin/sh\necho \"FAKE_NODE:\(marker):$*\"\n"
    try script.write(to: node, atomically: true, encoding: .utf8)
    try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: node.path)
    try "console.log('fake');\n".write(to: lib.appendingPathComponent("bin.js"), atomically: true, encoding: .utf8)
}

@discardableResult
private func runProcess(executable: URL,
                        arguments: [String] = [],
                        environment: [String: String],
                        stdin: String? = nil) throws -> (status: Int32, stdout: String, stderr: String) {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = environment
    let outPipe = Pipe()
    let errPipe = Pipe()
    process.standardOutput = outPipe
    process.standardError = errPipe
    var inputPipe: Pipe?
    if stdin != nil {
        let pipe = Pipe()
        process.standardInput = pipe
        inputPipe = pipe
    }
    try process.run()
    if let stdin, let inputPipe {
        inputPipe.fileHandleForWriting.write(Data(stdin.utf8))
        try? inputPipe.fileHandleForWriting.close()
    }
    process.waitUntilExit()
    let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    return (process.terminationStatus, out, err)
}

// MARK: - CLI wrapper

@Test func cliWrapperContainsFallbackLocationsAndSpotlightLookup() {
    let script = HarnessCLIInstaller.wrapperScript(
        appBundleURL: URL(fileURLWithPath: "/tmp/My Apps/DeepSeek Harness.app")
    )
    #expect(script.contains(HarnessCLIInstaller.marker))
    #expect(script.contains("INSTALLED_APP_DIR='/tmp/My Apps/DeepSeek Harness.app'"))
    #expect(script.contains("/Applications/DeepSeek Harness.app"))
    #expect(script.contains("$HOME/Applications/DeepSeek Harness.app"))
    #expect(script.contains("$HOME/Desktop/DeepSeek Harness.app"))
    #expect(script.contains("mdfind"))
    #expect(script.contains(HarnessCLIInstaller.bundleIdentifier))
    #expect(script.contains("dsh/lib/bin.js"))
    #expect(script.contains("dsh/node_modules/@deepseek-ai/dsh/lib/bin.js"))
}

@Test func cliWrapperFallsBackToHomeApplicationsAndDesktopWhenAppMoved() throws {
    for folder in ["Applications", "Desktop"] {
        let root = try makeTemporaryDirectory("harness-cli-moved")
        defer { try? FileManager.default.removeItem(at: root) }
        let home = root.appendingPathComponent("home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)

        let original = root.appendingPathComponent("Removed/DeepSeek Harness.app", isDirectory: true)
        let moved = home.appendingPathComponent("\(folder)/DeepSeek Harness.app", isDirectory: true)
        try makeFakeApp(at: moved, marker: folder)

        let wrapper = try HarnessCLIInstaller.install(appBundleURL: original, home: home)
        let result = try runProcess(
            executable: wrapper,
            arguments: ["web", "--help"],
            environment: ["HOME": home.path, "PATH": "/usr/bin:/bin"]
        )
        #expect(result.status == 0)
        #expect(result.stdout.contains("FAKE_NODE:\(folder):"))
        #expect(result.stdout.contains("dsh/lib/bin.js"))
        #expect(result.stdout.contains("web --help"))
    }
}

@Test func cliWrapperPrefersInstalledAppPathOverFallbacks() throws {
    let root = try makeTemporaryDirectory("harness-cli-priority")
    defer { try? FileManager.default.removeItem(at: root) }
    let home = root.appendingPathComponent("home", isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)

    let original = root.appendingPathComponent("Original/DeepSeek Harness.app", isDirectory: true)
    try makeFakeApp(at: original, marker: "ORIGINAL")
    let fallback = home.appendingPathComponent("Applications/DeepSeek Harness.app", isDirectory: true)
    try makeFakeApp(at: fallback, marker: "FALLBACK")

    let wrapper = try HarnessCLIInstaller.install(appBundleURL: original, home: home)
    let result = try runProcess(
        executable: wrapper,
        arguments: ["--version"],
        environment: ["HOME": home.path, "PATH": "/usr/bin:/bin"]
    )
    #expect(result.status == 0)
    #expect(result.stdout.contains("FAKE_NODE:ORIGINAL:"))
}

@Test func cliWrapperReportsMissingAppWhenNoCandidateHasRuntime() throws {
    let root = try makeTemporaryDirectory("harness-cli-missing")
    defer { try? FileManager.default.removeItem(at: root) }
    let home = root.appendingPathComponent("home", isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)

    let wrapper = try HarnessCLIInstaller.install(
        appBundleURL: root.appendingPathComponent("Nope/DeepSeek Harness.app"),
        home: home
    )
    let isolatedBin = root.appendingPathComponent("empty-bin", isDirectory: true)
    try FileManager.default.createDirectory(at: isolatedBin, withIntermediateDirectories: true)
    let result = try runProcess(
        executable: wrapper,
        environment: ["HOME": home.path, "PATH": isolatedBin.path]
    )
    #expect(result.status != 0)
    #expect(result.stderr.contains("runtime is missing"))
}

@Test func cliInstallerRefusesToOverwriteForeignDsh() throws {
    let home = try makeTemporaryDirectory("harness-cli-foreign")
    defer { try? FileManager.default.removeItem(at: home) }
    let directory = home.appendingPathComponent(".local/bin", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let destination = directory.appendingPathComponent("dsh")
    try "#!/bin/sh\necho foreign-dsh\n".write(to: destination, atomically: true, encoding: .utf8)

    var didThrow = false
    do {
        _ = try HarnessCLIInstaller.install(
            appBundleURL: URL(fileURLWithPath: "/tmp/DeepSeek Harness.app"),
            home: home
        )
    } catch {
        didThrow = true
    }
    #expect(didThrow)
    #expect(try String(contentsOf: destination, encoding: .utf8).contains("foreign-dsh"))
}

/// Runs the real bundled runtime through the generated wrapper. Enabled only when a
/// packaged app path is supplied so ordinary `swift test` stays independent of the build.
@Test(.enabled(if: ProcessInfo.processInfo.environment["DSH_TEST_REAL_APP"] != nil))
func cliWrapperRunsRealBundledRuntimeHelp() throws {
    let appPath = ProcessInfo.processInfo.environment["DSH_TEST_REAL_APP"] ?? ""
    let home = try makeTemporaryDirectory("harness-cli-real")
    defer { try? FileManager.default.removeItem(at: home) }
    let wrapper = try HarnessCLIInstaller.install(
        appBundleURL: URL(fileURLWithPath: appPath, isDirectory: true),
        home: home
    )
    let result = try runProcess(
        executable: wrapper,
        arguments: ["--help"],
        environment: [
            "HOME": home.path,
            "PATH": "/usr/bin:/bin",
            "DSH_HOME": home.appendingPathComponent(".dsh").path,
            "DSH_TELEMETRY_DISABLED": "1",
        ]
    )
    #expect(result.status == 0)
    #expect(!result.stdout.isEmpty)
}

// MARK: - Deep link queue

@Test func deepLinkQueueBuffersUntilReadyAndDeduplicatesIDs() {
    var queue = HarnessDeepLinkQueue()
    let url = URL(string: "dsh://conversation/42?source=test")!
    let first = HarnessDeepLinkEvent(id: "event-1", url: url)
    let second = HarnessDeepLinkEvent(id: "event-2", url: url)

    let firstAccepted = queue.enqueue(first)
    #expect(firstAccepted)
    let duplicateFirst = queue.enqueue(first)
    #expect(!duplicateFirst)
    #expect(queue.pendingCount == 1)
    let drainedBeforeReady = queue.drainIfReady()
    #expect(drainedBeforeReady.isEmpty)

    let ready = queue.markReady()
    #expect(ready == [first])
    #expect(queue.pendingCount == 0)

    // Same URL from a new open action is a new event and must still be delivered.
    let secondAccepted = queue.enqueue(second)
    #expect(secondAccepted)
    let drainedSecond = queue.drainIfReady()
    #expect(drainedSecond == [second])
    let duplicateSecond = queue.enqueue(second)
    #expect(!duplicateSecond)

    queue.markNotReady()
    let third = HarnessDeepLinkEvent(id: "event-3", url: url)
    let thirdAccepted = queue.enqueue(third)
    #expect(thirdAccepted)
    let drainedWhileNotReady = queue.drainIfReady()
    #expect(drainedWhileNotReady.isEmpty)
    let readyThird = queue.markReady()
    #expect(readyThird == [third])
}

@Test func deepLinkQueueRestoresFailedDeliveryInOriginalOrder() {
    var queue = HarnessDeepLinkQueue()
    let url = URL(string: "dsh://x")!
    let a = HarnessDeepLinkEvent(id: "a", url: url)
    let b = HarnessDeepLinkEvent(id: "b", url: url)
    let acceptedA = queue.enqueue(a)
    let acceptedB = queue.enqueue(b)
    #expect(acceptedA && acceptedB)
    let ready = queue.markReady()
    #expect(ready == [a, b])

    queue.markNotReady()
    queue.restore([a, b])
    #expect(queue.pendingCount == 2)
    let restored = queue.markReady()
    #expect(restored == [a, b])
}

// MARK: - File drop validation

@Test func fileDropValidatorAcceptsTextAndImageAndRejectsDirectoryOversizeAndMissing() throws {
    let root = try makeTemporaryDirectory("harness-drop")
    defer { try? FileManager.default.removeItem(at: root) }

    let text = root.appendingPathComponent("note.txt")
    try "hello".write(to: text, atomically: true, encoding: .utf8)
    let image = root.appendingPathComponent("pixel.png")
    try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Zb1cAAAAASUVORK5CYII=")!
        .write(to: image)
    let directory = root.appendingPathComponent("folder", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let oversized = root.appendingPathComponent("too-big.bin")
    FileManager.default.createFile(atPath: oversized.path, contents: nil)
    let handle = try FileHandle(forWritingTo: oversized)
    try handle.truncate(atOffset: UInt64(HarnessFileDropValidator.maxFileBytes + 1))
    try handle.close()
    let missing = root.appendingPathComponent("missing.txt")

    let selection = HarnessFileDropValidator.validate([text, image, directory, oversized, missing])

    #expect(selection.accepted == [text, image])
    #expect(selection.rejected.contains { $0.url == directory && $0.reason == .directory })
    #expect(selection.rejected.contains { $0.url == oversized && $0.reason == .tooLarge })
    #expect(selection.rejected.contains { $0.url == missing && $0.reason == .notAFile })
    let summary = selection.rejectedSummary ?? ""
    #expect(summary.contains("目录暂不支持拖入"))
    #expect(summary.contains("25 MB"))
    #expect(!summary.contains("hello"))
}

@Test func fileDropValidatorCapsSelectionAtEightFiles() throws {
    let root = try makeTemporaryDirectory("harness-drop-count")
    defer { try? FileManager.default.removeItem(at: root) }
    var files: [URL] = []
    for index in 0..<10 {
        let file = root.appendingPathComponent("file-\(index).txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        files.append(file)
    }
    let selection = HarnessFileDropValidator.validate(files)
    #expect(selection.accepted.count == 8)
    #expect(selection.rejected.count == 2)
    #expect(selection.rejected.allSatisfy { $0.reason == .tooMany })
    #expect(selection.rejectedSummary?.contains("最多添加 8 个文件") == true)
}

// MARK: - Runtime updater

private struct RuntimeFixture {
    let root: URL
    let home: URL
    let archive: URL
    let manifestURL: URL
    let manifest: HarnessRuntimeUpdateManifest
    let sha256: String
}

private func makeRuntimeFixture(version: String = "0.2.0",
                                sha256: String? = nil,
                                nodeExitStatus: Int = 0) throws -> RuntimeFixture {
    let root = try makeTemporaryDirectory("harness-updater")
    let home = root.appendingPathComponent("home", isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)

    let payload = root.appendingPathComponent("payload", isDirectory: true)
    let lib = payload.appendingPathComponent("dsh/lib", isDirectory: true)
    try FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
    let node = payload.appendingPathComponent("node")
    let nodeScript = nodeExitStatus == 0
        ? "#!/bin/sh\nif [ \"${2:-}\" = \"--version\" ]; then echo 0.0.0; fi\nexit 0\n"
        : "#!/bin/sh\nexit \(nodeExitStatus)\n"
    try nodeScript.write(to: node, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: node.path)
    try "console.log('fake bin');\n".write(to: lib.appendingPathComponent("bin.js"), atomically: true, encoding: .utf8)
    try "{\"name\":\"@deepseek-ai/dsh\",\"version\":\"\(version)\"}\n"
        .write(to: payload.appendingPathComponent("dsh/package.json"), atomically: true, encoding: .utf8)

    let archive = root.appendingPathComponent("runtime.zip")
    let ditto = try runProcess(
        executable: URL(fileURLWithPath: "/usr/bin/ditto"),
        arguments: ["-c", "-k", "--sequesterRsrc", payload.path, archive.path],
        environment: ProcessInfo.processInfo.environment
    )
    guard ditto.status == 0, FileManager.default.fileExists(atPath: archive.path) else {
        throw NSError(domain: "RuntimeFixture", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "ditto failed: \(ditto.stderr)"
        ])
    }

    let actualSHA = SHA256.hash(data: try Data(contentsOf: archive))
        .map { String(format: "%02x", $0) }.joined()
    let manifest = HarnessRuntimeUpdateManifest(
        version: version,
        url: archive,
        sha256: sha256 ?? actualSHA
    )
    let manifestURL = root.appendingPathComponent("manifest.json")
    try JSONEncoder().encode(manifest).write(to: manifestURL)
    return RuntimeFixture(root: root, home: home, archive: archive, manifestURL: manifestURL,
                          manifest: manifest, sha256: actualSHA)
}

@Test func runtimeUpdaterInstallsVerifiedArchiveAndLocatorUsesActiveSymlink() async throws {
    let fixture = try makeRuntimeFixture(version: "0.5.0")
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    let result = try await HarnessRuntimeUpdater.checkAndInstall(
        manifestURL: fixture.manifestURL,
        currentVersion: "0.1.2-alpha.2",
        home: fixture.home
    )
    guard case .installed(let version, let installedRoot) = result else {
        Issue.record("expected installed result, got \(result)")
        return
    }
    #expect(version == "0.5.0")
    #expect(installedRoot.lastPathComponent == "0.5.0")

    let updates = fixture.home
        .appendingPathComponent("Library/Application Support/DeepSeek Harness/runtime-updates", isDirectory: true)
    let active = updates.appendingPathComponent("active")
    let destination = try FileManager.default.destinationOfSymbolicLink(atPath: active.path)
    #expect(destination.hasSuffix("/runtime-updates/0.5.0"))

    let resolvedActive = active.resolvingSymlinksInPath()
    #expect(FileManager.default.isExecutableFile(atPath: resolvedActive.appendingPathComponent("node").path))
    #expect(FileManager.default.fileExists(
        atPath: resolvedActive.appendingPathComponent("dsh/lib/bin.js").path
    ))

    let launch = HarnessRuntimeLocator.launchSpec(
        bundleResourceURL: nil,
        home: fixture.home,
        environment: [:]
    )
    #expect(launch != nil)
    #expect(launch?.executable.path == resolvedActive.appendingPathComponent("node").path)
    #expect(launch?.entry.lastPathComponent == "bin.js")
    #expect(launch?.version == "0.5.0")
    #expect(launch?.arguments.contains("web") == true)
    #expect(launch?.arguments.contains("--no-open") == true)

    let sameVersion = try await HarnessRuntimeUpdater.checkAndInstall(
        manifestURL: fixture.manifestURL,
        currentVersion: "0.5.0",
        home: fixture.home
    )
    guard case .upToDate(let reportedSame) = sameVersion else {
        Issue.record("expected upToDate for identical version")
        return
    }
    #expect(reportedSame == "0.5.0")

    let olderManifest = try await HarnessRuntimeUpdater.checkAndInstall(
        manifestURL: fixture.manifestURL,
        currentVersion: "0.6.0",
        home: fixture.home
    )
    guard case .upToDate(let reportedNewer) = olderManifest else {
        Issue.record("expected upToDate when manifest is older than current")
        return
    }
    #expect(reportedNewer == "0.6.0")
}

@Test func runtimeUpdaterRejectsSHA256MismatchWithoutActivatingRuntime() async throws {
    let fixture = try makeRuntimeFixture(version: "0.5.0", sha256: String(repeating: "0", count: 64))
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    do {
        _ = try await HarnessRuntimeUpdater.checkAndInstall(
            manifestURL: fixture.manifestURL,
            currentVersion: "0.1.2-alpha.2",
            home: fixture.home
        )
        Issue.record("expected checksum failure")
    } catch {
        #expect(error.localizedDescription.contains("SHA-256"))
    }

    let updates = fixture.home
        .appendingPathComponent("Library/Application Support/DeepSeek Harness/runtime-updates", isDirectory: true)
    #expect(!FileManager.default.fileExists(atPath: updates.appendingPathComponent("active").path))
    #expect(!FileManager.default.fileExists(atPath: updates.appendingPathComponent("0.5.0").path))
    let launch = HarnessRuntimeLocator.launchSpec(
        bundleResourceURL: nil,
        home: fixture.home,
        environment: [:]
    )
    #expect(launch == nil)
}

@Test func runtimeUpdaterReturnsUnavailableWithoutManifest() async throws {
    let result = try await HarnessRuntimeUpdater.checkAndInstall(
        manifestURL: nil,
        currentVersion: "0.1.2-alpha.2"
    )
    guard case .unavailable = result else {
        Issue.record("expected unavailable result")
        return
    }
}

@Test func runtimeUpdaterVerifiesEd25519SignatureAndDoesNotInstallOnTamper() async throws {
    let fixture = try makeRuntimeFixture(version: "0.6.0")
    defer { try? FileManager.default.removeItem(at: fixture.root) }

    let key = Curve25519.Signing.PrivateKey()
    let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
    let payload = HarnessRuntimeUpdateManifest(version: "0.6.0", url: fixture.archive, sha256: fixture.sha256)
    let signature = try key.signature(for: payload.signingPayload).base64EncodedString()
    let signed = HarnessRuntimeUpdateManifest(version: "0.6.0", url: fixture.archive,
                                              sha256: fixture.sha256, signature: signature)
    let signedURL = fixture.root.appendingPathComponent("manifest-signed.json")
    try JSONEncoder().encode(signed).write(to: signedURL)

    // `availableUpdate` verifies the signature and never creates installation state.
    let available = try await HarnessRuntimeUpdater.availableUpdate(
        manifestURL: signedURL,
        currentVersion: "0.1.2-alpha.2",
        signaturePublicKeyBase64: publicKey
    )
    #expect(available?.version == "0.6.0")
    let updates = HarnessRuntimeUpdateState.updatesDirectory(home: fixture.home)
    #expect(!FileManager.default.fileExists(atPath: updates.path))

    // Tampering with a signed field invalidates the signature.
    let tampered = HarnessRuntimeUpdateManifest(version: "0.6.1", url: fixture.archive,
                                                 sha256: fixture.sha256, signature: signature)
    let tamperedURL = fixture.root.appendingPathComponent("manifest-tampered.json")
    try JSONEncoder().encode(tampered).write(to: tamperedURL)
    do {
        _ = try await HarnessRuntimeUpdater.checkAndInstall(
            manifestURL: tamperedURL,
            currentVersion: "0.1.2-alpha.2",
            signaturePublicKeyBase64: publicKey,
            home: fixture.home
        )
        Issue.record("expected signature failure")
    } catch {
        #expect(error.localizedDescription.contains("签名"))
    }
    #expect(!FileManager.default.fileExists(atPath: updates.appendingPathComponent("active").path))

    // When a public key is configured, an unsigned manifest is rejected.
    do {
        _ = try await HarnessRuntimeUpdater.checkAndInstall(
            manifestURL: fixture.manifestURL,
            currentVersion: "0.1.2-alpha.2",
            signaturePublicKeyBase64: publicKey,
            home: fixture.home
        )
        Issue.record("expected missing signature failure")
    } catch {
        #expect(error.localizedDescription.contains("signature"))
    }

    let result = try await HarnessRuntimeUpdater.checkAndInstall(
        manifestURL: signedURL,
        currentVersion: "0.1.2-alpha.2",
        signaturePublicKeyBase64: publicKey,
        home: fixture.home
    )
    guard case .installed(let version, _) = result else {
        Issue.record("expected signed install to succeed")
        return
    }
    #expect(version == "0.6.0")
}

@Test func runtimeUpdaterPreflightFailureKeepsPreviousActiveRuntime() async throws {
    let good = try makeRuntimeFixture(version: "0.2.0")
    defer { try? FileManager.default.removeItem(at: good.root) }
    let first = try await HarnessRuntimeUpdater.checkAndInstall(
        manifestURL: good.manifestURL,
        currentVersion: "0.1.0",
        home: good.home
    )
    guard case .installed = first else {
        Issue.record("expected initial install")
        return
    }

    let bad = try makeRuntimeFixture(version: "0.3.0", nodeExitStatus: 7)
    defer { try? FileManager.default.removeItem(at: bad.root) }
    do {
        _ = try await HarnessRuntimeUpdater.checkAndInstall(
            manifestURL: bad.manifestURL,
            currentVersion: "0.2.0",
            home: good.home
        )
        Issue.record("expected preflight failure")
    } catch {
        #expect(error.localizedDescription.contains("预检"))
    }

    let updates = HarnessRuntimeUpdateState.updatesDirectory(home: good.home)
    let active = updates.appendingPathComponent("active")
    let target = try FileManager.default.destinationOfSymbolicLink(atPath: active.path)
    #expect(target.hasSuffix("/0.2.0"))
    #expect(!FileManager.default.fileExists(atPath: updates.appendingPathComponent("0.3.0").path))
    #expect(HarnessRuntimeUpdateState.loadPendingRollback(home: good.home)?.installedVersion == "0.2.0")
    let launch = HarnessRuntimeLocator.launchSpec(bundleResourceURL: nil, home: good.home, environment: [:])
    #expect(launch?.version == "0.2.0")
}

@Test func runtimeUpdaterRollbackAndConfirmHealthyFlow() async throws {
    let old = try makeRuntimeFixture(version: "0.2.0")
    defer { try? FileManager.default.removeItem(at: old.root) }
    _ = try await HarnessRuntimeUpdater.checkAndInstall(
        manifestURL: old.manifestURL,
        currentVersion: "0.1.0",
        home: old.home
    )

    let newer = try makeRuntimeFixture(version: "0.3.0")
    defer { try? FileManager.default.removeItem(at: newer.root) }
    _ = try await HarnessRuntimeUpdater.checkAndInstall(
        manifestURL: newer.manifestURL,
        currentVersion: "0.2.0",
        home: old.home
    )
    let updates = HarnessRuntimeUpdateState.updatesDirectory(home: old.home)
    let active = updates.appendingPathComponent("active")

    let pending = HarnessRuntimeUpdateState.loadPendingRollback(home: old.home)
    #expect(pending?.installedVersion == "0.3.0")
    #expect(pending?.previousTarget?.hasSuffix("/0.2.0") == true)

    let record = HarnessRuntimeUpdateState.rollbackIfPending(home: old.home)
    #expect(record?.installedVersion == "0.3.0")
    #expect(HarnessRuntimeUpdateState.loadPendingRollback(home: old.home) == nil)
    let rolledBackTarget = try FileManager.default.destinationOfSymbolicLink(atPath: active.path)
    #expect(rolledBackTarget.hasSuffix("/0.2.0"))
    #expect(HarnessRuntimeLocator.launchSpec(bundleResourceURL: nil, home: old.home, environment: [:])?.version == "0.2.0")

    // Reinstall and confirm health: pending state is cleared and rollback no longer fires.
    _ = try await HarnessRuntimeUpdater.checkAndInstall(
        manifestURL: newer.manifestURL,
        currentVersion: "0.2.0",
        home: old.home
    )
    #expect(HarnessRuntimeUpdateState.loadPendingRollback(home: old.home)?.installedVersion == "0.3.0")
    #expect(HarnessRuntimeUpdateState.confirmHealthy(home: old.home))
    #expect(HarnessRuntimeUpdateState.loadPendingRollback(home: old.home) == nil)
    #expect(HarnessRuntimeUpdateState.rollbackIfPending(home: old.home) == nil)
    let activeTarget = try FileManager.default.destinationOfSymbolicLink(atPath: active.path)
    #expect(activeTarget.hasSuffix("/0.3.0"))
}

@Test func runtimeRollbackWithoutPreviousRuntimeRemovesActiveLink() async throws {
    let first = try makeRuntimeFixture(version: "0.4.0")
    defer { try? FileManager.default.removeItem(at: first.root) }
    _ = try await HarnessRuntimeUpdater.checkAndInstall(
        manifestURL: first.manifestURL,
        currentVersion: "0.1.0",
        home: first.home
    )
    let updates = HarnessRuntimeUpdateState.updatesDirectory(home: first.home)
    let active = updates.appendingPathComponent("active")
    #expect(HarnessRuntimeUpdateState.loadPendingRollback(home: first.home)?.previousTarget == nil)
    let record = HarnessRuntimeUpdateState.rollbackIfPending(home: first.home)
    #expect(record?.installedVersion == "0.4.0")
    #expect(!FileManager.default.fileExists(atPath: active.path))
    #expect(HarnessRuntimeUpdateState.loadPendingRollback(home: first.home) == nil)
}

@Test func runtimeBackgroundUpdatePolicyParsesAndClampsEnvironment() {
    typealias Policy = HarnessRuntimeUpdateBackgroundPolicy
    #expect(Policy.interval(environment: [:]) == 21_600)
    #expect(Policy.initialDelay(environment: [:]) == 30)
    #expect(Policy.interval(environment: ["DSH_RUNTIME_UPDATE_INTERVAL": "10"]) == 60)
    #expect(Policy.interval(environment: ["DSH_RUNTIME_UPDATE_INTERVAL": "999999999"]) == 604_800)
    #expect(Policy.interval(environment: ["DSH_RUNTIME_UPDATE_INTERVAL": "bad"]) == 21_600)
    #expect(Policy.initialDelay(environment: ["DSH_RUNTIME_UPDATE_INITIAL_DELAY": "0"]) == 0)
    #expect(Policy.initialDelay(environment: ["DSH_RUNTIME_UPDATE_INITIAL_DELAY": "999999"]) == 3_600)
    #expect(Policy.initialDelay(environment: ["DSH_RUNTIME_UPDATE_INITIAL_DELAY": "oops"]) == 30)
}

@Test func webCompatScriptTargetsAnchorPositioningWithoutNetwork() {
    let script = HarnessWebCompatScript.anchorFallback
    #expect(script.contains("__DSH_ANCHOR_FALLBACK__"))
    #expect(script.contains("CSS.supports('anchor-name: --probe')"))
    #expect(script.contains("data-menu-material"))
    #expect(script.contains("data-model-menu"))
    #expect(script.contains("data-menu-backing"))
    #expect(script.contains("aria-expanded"))
    #expect(script.contains("requestAnimationFrame"))
    #expect(!script.contains("fetch("))
    #expect(!script.contains("XMLHttpRequest"))
    #expect(!script.contains("WebSocket"))
}

@Test func cliInstallerReportsStateAndRemovesOnlyManagedWrapper() throws {
    let home = try makeTemporaryDirectory("harness-cli-state")
    defer { try? FileManager.default.removeItem(at: home) }

    #expect(HarnessCLIInstaller.state(home: home) == .notInstalled)
    let destination = try HarnessCLIInstaller.install(
        appBundleURL: URL(fileURLWithPath: "/tmp/DeepSeek Harness.app"),
        home: home
    )
    #expect(HarnessCLIInstaller.state(home: home) == .managed(destination))
    try HarnessCLIInstaller.remove(home: home)
    #expect(HarnessCLIInstaller.state(home: home) == .notInstalled)
    #expect(!FileManager.default.fileExists(atPath: destination.path))

    let directory = home.appendingPathComponent(".local/bin", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let foreign = directory.appendingPathComponent("dsh")
    try "#!/bin/sh\necho external\n".write(to: foreign, atomically: true, encoding: .utf8)
    #expect(HarnessCLIInstaller.state(home: home) == .foreign(foreign))
    var didThrow = false
    do {
        try HarnessCLIInstaller.remove(home: home)
    } catch {
        didThrow = true
    }
    #expect(didThrow)
    #expect(FileManager.default.fileExists(atPath: foreign.path))
}
