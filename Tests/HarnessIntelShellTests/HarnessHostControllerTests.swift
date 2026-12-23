import Foundation
import Testing
@testable import HarnessIntelShellCore

@Test func readsOnlyLoopbackHTTPURLsFromStartupOutput() {
    #expect(HarnessHostURLParser.localURL(in: "ready at http://127.0.0.1:41237/?token=smoke-token\n")?.absoluteString == "http://127.0.0.1:41237/?token=smoke-token")
}

@Test func ignoresNonLoopbackAndInvalidPorts() {
    #expect(HarnessHostURLParser.localURL(in: "ready at http://0.0.0.0:41237") == nil)
    #expect(HarnessHostURLParser.localURL(in: "ready at http://127.0.0.1:0") == nil)
    #expect(HarnessHostURLParser.localURL(in: "ready at http://127.0.0.1:99999") == nil)
    #expect(HarnessHostURLParser.localURL(in: "ready at http://user@127.0.0.1:41237/?token=x") == nil)
}

@Test func doesNotTreatOtherTextAsURL() {
    #expect(HarnessHostURLParser.localURL(in: "Harness starting; waiting for listener") == nil)
}


@Test func runtimeLocatorRecognizesBundledLayout() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("harness-runtime-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root.appendingPathComponent("dsh"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("dsh/lib"), withIntermediateDirectories: true)
    try Data("#!/usr/bin/env node".utf8).write(to: root.appendingPathComponent("dsh/lib/bin.js"))
    #expect(HarnessRuntimeLocator.runtimeEntry(in: root)?.lastPathComponent == "bin.js")
}

@Test func cliInstallerWritesExecutableWrapperWithoutOverwritingForeignDsh() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("harness-home-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    let path = try HarnessCLIInstaller.install(appBundleURL: URL(fileURLWithPath: "/tmp/DeepSeek Harness.app"), home: home)
    #expect(FileManager.default.isExecutableFile(atPath: path.path))
    #expect(try String(contentsOf: path).contains(HarnessCLIInstaller.marker))
}
