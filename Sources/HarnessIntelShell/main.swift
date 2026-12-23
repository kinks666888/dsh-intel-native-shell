import AppKit
import SwiftUI
import UserNotifications
import UniformTypeIdentifiers
import WebKit
import HarnessIntelShellCore

@main
struct HarnessIntelShellApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup(id: "main") {
            HarnessWindowView(controller: appDelegate.controller)
                .frame(minWidth: 900, minHeight: 620)
                .background(WindowOpenRegistrar())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("关于 DeepSeek Harness") { NSApp.orderFrontStandardAboutPanel(nil) }
            }
            CommandMenu("DeepSeek Harness") {
                Button("重新启动 Host") { appDelegate.controller.restart() }
                Button("管理 dsh 命令…") { appDelegate.manageCLI() }
                Button("检查 runtime 更新") { appDelegate.checkRuntimeUpdate() }
                Button("检查 macOS 权限") { appDelegate.showPermissionReport() }
                Divider()
                Button("运行诊断…") { appDelegate.showDiagnostics() }
                Button("请求通知权限") { appDelegate.requestNotificationPermission() }
                Button("发送测试通知") { appDelegate.sendTestNotification() }
            }
        }
    }
}

private struct WindowOpenRegistrar: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear {
                AppDelegate.shared?.openMainWindowAction = { openWindow(id: "main") }
            }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    static weak var shared: AppDelegate?
    let controller = HarnessHostController()
    var openMainWindowAction: (() -> Void)?
    private var statusItem: NSStatusItem?
    private var updateMenuItem: NSMenuItem?
    private var suppressQuitConfirmation = false
    private static let skipQuitConfirmationKey = "skipQuitConfirmation"

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        UNUserNotificationCenter.current().delegate = self
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleWillPowerOff),
            name: NSWorkspace.willPowerOffNotification,
            object: nil
        )
        installStatusItem()
        controller.infoHandler = { [weak self] title, message in self?.showInfo(title: title, message: message) }
        controller.hostExitHandler = { [weak self] status in self?.reportHostExit(status: status) }
        controller.runtimeUpdateAvailabilityHandler = { [weak self] version in
            self?.handleRuntimeUpdateAvailability(version)
        }
        controller.start()
    }

    @objc private func handleWillPowerOff() {
        suppressQuitConfirmation = true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showMainWindow() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !suppressQuitConfirmation,
              !UserDefaults.standard.bool(forKey: Self.skipQuitConfirmationKey),
              controller.isHostActive else {
            return .terminateNow
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "退出 DeepSeek Harness？"
        alert.informativeText = "退出将停止本地 Harness Host，正在运行的任务将会中断。"
        alert.addButton(withTitle: "退出")
        alert.addButton(withTitle: "取消")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "以后不再提示"
        let response = alert.runModal()
        if alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(true, forKey: Self.skipQuitConfirmationKey)
        }
        return response == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.stop()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(controller.handleDeepLink)
        showMainWindow()
    }

    func application(_ application: NSApplication, openFiles filenames: [String]) {
        filenames.map(URL.init(fileURLWithPath:)).forEach(controller.handleDeepLink)
        showMainWindow()
        NSApp.reply(toOpenOrPrint: .success)
    }

    func manageCLI() {
        switch HarnessCLIInstaller.state() {
        case .notInstalled:
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "安装 dsh 命令"
            alert.informativeText = "尚未安装 dsh 命令。将写入：\n~/.local/bin/dsh"
            alert.addButton(withTitle: "安装")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn { installCLI() }
        case .managed(let url):
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "管理 dsh 命令"
            alert.informativeText = "已安装：\n\(url.path)\n\n如果终端找不到 dsh，请把 ~/.local/bin 加入 PATH。"
            alert.addButton(withTitle: "修复 / 重新安装")
            alert.addButton(withTitle: "移除")
            alert.addButton(withTitle: "取消")
            switch alert.runModal() {
            case .alertFirstButtonReturn: installCLI()
            case .alertSecondButtonReturn: removeCLI()
            default: break
            }
        case .foreign(let url):
            showInfo(title: "检测到外部 dsh",
                     message: "已有非本 App 管理的 dsh：\n\(url.path)\n\n为安全起见不会覆盖或删除它。")
        }
    }

    func installCLI() {
        do {
            let path = try HarnessCLIInstaller.install(appBundleURL: Bundle.main.bundleURL)
            showInfo(title: "dsh CLI 已安装", message: "已写入：\n\(path.path)\n\n如果当前终端找不到 dsh，请把 ~/.local/bin 加入 PATH。")
        } catch {
            showInfo(title: "dsh CLI 安装失败", message: error.localizedDescription)
        }
    }

    func removeCLI() {
        do {
            try HarnessCLIInstaller.remove()
            showInfo(title: "dsh 命令已移除", message: "已移除：\n~/.local/bin/dsh")
        } catch {
            showInfo(title: "移除 dsh 命令失败", message: error.localizedDescription)
        }
    }

    func checkRuntimeUpdate() {
        controller.checkRuntimeUpdate()
    }

    func showPermissionReport() {
        showInfo(title: "macOS 权限检查", message: NativePermissionDiagnostics.report())
    }

    func showDiagnostics() {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
        let runtime = controller.runtimeVersion ?? "未就绪"
        let state: String
        switch controller.state {
        case .starting: state = "启动中"
        case .ready(let url): state = "运行中（\(url.host ?? "127.0.0.1"):\(url.port ?? 0)）"
        case .failed(let message): state = "失败：\(message)"
        case .stopped: state = "已停止"
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dshHome = ProcessInfo.processInfo.environment["DSH_HOME"] ?? "\(home)/.dsh"
        let report = """
        DeepSeek Harness 原生壳 \(version)
        Runtime：\(runtime)
        Host：\(state)
        Host 进程：\(controller.isHostActive ? "活动" : "未运行")
        DSH_HOME：\(dshHome)
        \(controller.runtimeUpdateDiagnostics())

        权限状态：
        \(NativePermissionDiagnostics.report())
        """
        showInfo(title: "运行诊断", message: report)
    }

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            Task { @MainActor in
                if let error {
                    self.showInfo(title: "通知权限请求失败", message: error.localizedDescription)
                } else {
                    self.showInfo(title: "通知权限", message: granted ? "已允许通知。" : "未允许通知，可在系统设置中修改。")
                }
            }
        }
    }

    /// Explicit, user-initiated test notification. It never requests authorization
    /// without first telling the user and letting them choose.
    func sendTestNotification() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            Task { @MainActor in
                switch settings.authorizationStatus {
                case .authorized, .provisional:
                    self.deliverNotification(title: "DeepSeek Harness 测试通知",
                                             body: "桌面通知已可用。",
                                             fallback: nil)
                case .notDetermined:
                    let alert = NSAlert()
                    alert.alertStyle = .informational
                    alert.messageText = "发送测试通知需要通知权限"
                    alert.informativeText = "点击“请求权限”后，macOS 会显示系统授权提示；也可以取消。"
                    alert.addButton(withTitle: "请求权限")
                    alert.addButton(withTitle: "取消")
                    if alert.runModal() == .alertFirstButtonReturn {
                        self.requestNotificationPermission()
                    }
                default:
                    self.showInfo(title: "通知未授权",
                                  message: "请在 系统设置 > 通知 中允许 DeepSeek Harness 发送通知，然后重试。")
                }
            }
        }
    }

    private func reportHostExit(status: Int32) {
        let title = "Harness Host 已退出"
        let body = "退出状态码：\(status)。可打开 DeepSeek Harness 重启 Host。"
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            Task { @MainActor in
                let allowed: [UNAuthorizationStatus] = [.authorized, .provisional]
                if allowed.contains(settings.authorizationStatus) {
                    self?.deliverNotification(title: title, body: body, fallback: { [weak self] in
                        self?.showInfo(title: title, message: "状态码：\(status)")
                    })
                } else {
                    self?.showInfo(title: title, message: "状态码：\(status)")
                }
            }
        }
    }

    private func deliverNotification(title: String, body: String, fallback: (() -> Void)?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor in
                if let fallback {
                    fallback()
                } else {
                    self?.showInfo(title: "通知发送失败", message: error?.localizedDescription ?? "未知错误")
                }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "DeepSeek Harness")
        let menu = NSMenu()
        menu.addItem(withTitle: "显示 DeepSeek Harness", action: #selector(showMainWindow), keyEquivalent: "")
        menu.addItem(withTitle: "重新启动 Host", action: #selector(restartHost), keyEquivalent: "")
        menu.addItem(withTitle: "管理 dsh 命令…", action: #selector(installCLIFromMenu), keyEquivalent: "")
        updateMenuItem = menu.addItem(withTitle: "检查 runtime 更新", action: #selector(checkUpdateFromMenu), keyEquivalent: "")
        menu.addItem(withTitle: "检查 macOS 权限", action: #selector(showPermissionsFromMenu), keyEquivalent: "")
        menu.addItem(withTitle: "运行诊断…", action: #selector(showDiagnosticsFromMenu), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        item.menu = menu
        statusItem = item
    }

    /// Background checks never install or pop an alert. They update the status menu title
    /// and, only when notifications are already authorized, post a quiet notice.
    private func handleRuntimeUpdateAvailability(_ version: String?) {
        if let version {
            updateMenuItem?.title = "安装 runtime 更新（\(version)）"
            UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
                let allowed: [UNAuthorizationStatus] = [.authorized, .provisional]
                guard allowed.contains(settings.authorizationStatus) else { return }
                Task { @MainActor in
                    self?.deliverNotification(title: "runtime 更新可用",
                                              body: "版本 \(version) 已可用，可在菜单栏安装。",
                                              fallback: nil)
                }
            }
        } else {
            updateMenuItem?.title = "检查 runtime 更新"
        }
    }

    @objc func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) && $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
        } else if let openMainWindowAction {
            openMainWindowAction()
        } else if let window = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func restartHost() { controller.restart() }
    @objc private func installCLIFromMenu() { manageCLI() }
    @objc private func checkUpdateFromMenu() { checkRuntimeUpdate() }
    @objc private func showPermissionsFromMenu() { showPermissionReport() }
    @objc private func showDiagnosticsFromMenu() { showDiagnostics() }
    @objc private func quit() { NSApp.terminate(nil) }

    private func showInfo(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}

@MainActor
final class HarnessHostController: ObservableObject {
    enum State: Equatable {
        case starting
        case ready(URL)
        case failed(String)
        case stopped
    }

    @Published private(set) var state: State = .starting
    @Published private(set) var pendingDeepLinks: [HarnessDeepLinkEvent] = []
    @Published private(set) var runtimeVersion: String?
    @Published private(set) var availableRuntimeVersion: String?
    var infoHandler: ((String, String) -> Void)?
    var hostExitHandler: ((Int32) -> Void)?
    var runtimeUpdateAvailabilityHandler: ((String?) -> Void)?
    var isHostActive: Bool {
        if process?.isRunning == true { return true }
        switch state {
        case .starting, .ready: return true
        default: return false
        }
    }
    private var process: Process?
    private var output: Pipe?
    private var outputBuffer = ""
    private var isStopping = false
    private var usingUpdatedRuntime = false
    private var attemptedRuntimeRollback = false
    private var isCheckingRuntimeUpdate = false
    private var backgroundUpdateTask: Task<Void, Never>?
    private let homeDirectory = FileManager.default.homeDirectoryForCurrentUser

    func start() {
        guard process?.isRunning != true else { return }
        outputBuffer = ""
        isStopping = false
        attemptedRuntimeRollback = false
        state = .starting
        backgroundUpdateTask?.cancel()
        backgroundUpdateTask = nil
        guard let launch = Self.findLaunchSpec() else {
            state = .failed("找不到内置 Harness runtime，也找不到 dsh。请重新打包 App，或先安装 DeepSeek Harness CLI。")
            return
        }
        usingUpdatedRuntime = launch.usingUpdateRoot
        runtimeVersion = launch.runtimeVersion

        let child = Process()
        let pipe = Pipe()
        child.executableURL = launch.executable
        child.arguments = launch.arguments
        child.standardOutput = pipe
        child.standardError = pipe
        child.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        child.environment = launch.environment
        child.terminationHandler = { [weak self] process in
            Task { @MainActor in
                guard let self, !self.isStopping else { return }
                self.process = nil
                self.output?.fileHandleForReading.readabilityHandler = nil
                self.output = nil
                self.handleUnexpectedHostExit(status: process.terminationStatus)
            }
        }
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor in self?.consume(text) }
        }

        do {
            try child.run()
            process = child
            output = pipe
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(45))
                guard let self, case .starting = self.state else { return }
                self.isStopping = true
                self.process?.terminate()
                self.process = nil
                self.output?.fileHandleForReading.readabilityHandler = nil
                self.output = nil
                self.cancelBackgroundRuntimeChecks()
                if self.attemptRuntimeRollback() { return }
                self.state = .failed("Harness Host 45 秒内没有完成启动。请检查 CLI 输出或重试。")
            }
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            if attemptRuntimeRollback() { return }
            state = .failed("启动 Harness Host 失败：\(error.localizedDescription)")
        }
    }

    private func handleUnexpectedHostExit(status: Int32) {
        cancelBackgroundRuntimeChecks()
        if attemptRuntimeRollback() { return }
        state = .failed("Harness Host 已退出（状态码 \(status)）。")
        if let handler = hostExitHandler {
            handler(status)
        } else {
            infoHandler?("Harness Host 已退出", "状态码：\(status)")
        }
    }

    /// If this launch used a freshly updated runtime and the Host never became ready,
    /// revert `active` to the previous runtime once and restart.
    private func attemptRuntimeRollback() -> Bool {
        guard usingUpdatedRuntime, !attemptedRuntimeRollback else { return false }
        attemptedRuntimeRollback = true
        guard let record = HarnessRuntimeUpdateState.rollbackIfPending(home: homeDirectory) else {
            return false
        }
        usingUpdatedRuntime = false
        isStopping = false
        infoHandler?("runtime 更新已回滚",
                     "新版本 \(record.installedVersion) 启动失败，已回退到上一 runtime 并重新启动。")
        restart()
        return true
    }

    func restart() {
        stop()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            self?.start()
        }
    }

    private func cancelBackgroundRuntimeChecks() {
        backgroundUpdateTask?.cancel()
        backgroundUpdateTask = nil
    }

    func stop() {
        cancelBackgroundRuntimeChecks()
        output?.fileHandleForReading.readabilityHandler = nil
        output = nil
        guard let process, process.isRunning else {
            state = .stopped
            return
        }
        isStopping = true
        state = .stopped
        process.terminate()
        self.process = nil
    }

    func handleDeepLink(_ url: URL) {
        pendingDeepLinks.append(HarnessDeepLinkEvent(url: url))
    }

    func acknowledgeDeepLinks(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        let delivered = Set(ids)
        pendingDeepLinks.removeAll { delivered.contains($0.id) }
    }

    func checkRuntimeUpdate() {
        guard !isCheckingRuntimeUpdate else { return }
        isCheckingRuntimeUpdate = true
        let manifestURL = Self.runtimeUpdateManifestURL()
        let current = runtimeVersion
        let publicKey = Self.runtimeUpdatePublicKey()
        Task { @MainActor [weak self] in
            defer { self?.isCheckingRuntimeUpdate = false }
            do {
                let result = try await HarnessRuntimeUpdater.checkAndInstall(
                    manifestURL: manifestURL,
                    currentVersion: current,
                    signaturePublicKeyBase64: publicKey
                )
                guard let self else { return }
                switch result {
                case .unavailable:
                    self.infoHandler?("runtime 更新", "未配置更新清单。可通过 DSH_RUNTIME_UPDATE_URL 指定一个 JSON 清单 URL。")
                case .upToDate(let version):
                    self.infoHandler?("runtime 更新", "当前已是最新版本\(version.map { "（\($0)）" } ?? "")。")
                case .installed(let version, _):
                    self.setAvailableRuntimeVersion(nil)
                    self.infoHandler?("runtime 已更新", "已安装版本 \(version)，正在重启 Harness Host。")
                    self.restart()
                }
            } catch {
                self?.infoHandler?("runtime 更新失败", error.localizedDescription)
            }
        }
    }

    private func setAvailableRuntimeVersion(_ version: String?) {
        guard availableRuntimeVersion != version else { return }
        availableRuntimeVersion = version
        runtimeUpdateAvailabilityHandler?(version)
    }

    private func scheduleBackgroundRuntimeCheckIfNeeded() {
        guard backgroundUpdateTask == nil, let manifestURL = Self.runtimeUpdateManifestURL() else { return }
        let environment = ProcessInfo.processInfo.environment
        let initialDelay = HarnessRuntimeUpdateBackgroundPolicy.initialDelay(environment: environment)
        let interval = HarnessRuntimeUpdateBackgroundPolicy.interval(environment: environment)
        backgroundUpdateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(initialDelay))
            while !Task.isCancelled {
                guard let self else { return }
                if !self.isCheckingRuntimeUpdate {
                    do {
                        let manifest = try await HarnessRuntimeUpdater.availableUpdate(
                            manifestURL: manifestURL,
                            currentVersion: self.runtimeVersion,
                            signaturePublicKeyBase64: Self.runtimeUpdatePublicKey()
                        )
                        if let manifest { self.setAvailableRuntimeVersion(manifest.version) }
                    } catch {
                        // Background checks never show alerts or interrupt the Host.
                    }
                }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func consume(_ text: String) {
        outputBuffer.append(text)
        if outputBuffer.count > 32_768 { outputBuffer = String(outputBuffer.suffix(8_192)) }
        guard case .starting = state, let url = HarnessHostURLParser.localURL(in: outputBuffer) else { return }
        state = .ready(url)
        HarnessRuntimeUpdateState.confirmHealthy(home: homeDirectory)
        if let available = availableRuntimeVersion, available == runtimeVersion {
            setAvailableRuntimeVersion(nil)
        }
        scheduleBackgroundRuntimeCheckIfNeeded()
    }

    private struct LaunchSpec {
        let executable: URL
        let arguments: [String]
        let environment: [String: String]
        let runtimeVersion: String?
        let usingUpdateRoot: Bool
    }

    private static func findLaunchSpec() -> LaunchSpec? {
        var environment = ProcessInfo.processInfo.environment
        environment["DSH_HOME"] = environment["DSH_HOME"]
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".dsh").path
        environment["DSH_TELEMETRY_DISABLED"] = environment["DSH_TELEMETRY_DISABLED"] ?? "1"
        if let runtime = HarnessRuntimeLocator.launchSpec(bundleResourceURL: Bundle.main.resourceURL, environment: environment) {
            let bundledBin = runtime.root.appendingPathComponent("dsh/node_modules/.bin").path
            environment["PATH"] = [bundledBin, runtime.root.path, environment["PATH"]]
                .compactMap { $0 }
                .joined(separator: ":")
            let active = HarnessRuntimeLocator.activeUpdateRoot(home: FileManager.default.homeDirectoryForCurrentUser)
            let usingUpdateRoot = active != nil
                && runtime.root.resolvingSymlinksInPath().path == active?.resolvingSymlinksInPath().path
            return LaunchSpec(executable: runtime.executable, arguments: runtime.arguments,
                              environment: environment, runtimeVersion: runtime.version,
                              usingUpdateRoot: usingUpdateRoot)
        }
        guard let dsh = findExternalDsh() else { return nil }
        return LaunchSpec(executable: dsh,
                          arguments: ["web", "--host", "127.0.0.1", "--port", "0", "--no-open"],
                          environment: environment, runtimeVersion: nil, usingUpdateRoot: false)
    }

    private static func findExternalDsh() -> URL? {
        let inherited = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        let paths = inherited + [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
            "/usr/local/bin", "/opt/homebrew/bin", "/usr/bin", "/bin",
        ]
        for path in paths {
            let candidate = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("dsh")
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    func runtimeUpdateDiagnostics() -> String {
        let manifest = Self.runtimeUpdateManifestURL() == nil ? "未配置" : "已配置"
        let key = Self.runtimeUpdatePublicKey() == nil ? "未配置" : "已配置"
        let available = availableRuntimeVersion.map { "可用版本 \($0)" } ?? "无"
        return "更新清单：\(manifest)；签名公钥：\(key)；后台发现：\(available)"
    }

    private static func runtimeUpdatePublicKey() -> String? {
        if let value = ProcessInfo.processInfo.environment["DSH_RUNTIME_UPDATE_PUBLIC_KEY"],
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return value
        }
        if let value = Bundle.main.object(forInfoDictionaryKey: "DSHRuntimeUpdatePublicKey") as? String,
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return value
        }
        let local = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DeepSeek Harness/runtime-update.pub")
        guard let value = try? String(contentsOf: local, encoding: .utf8) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func runtimeUpdateManifestURL() -> URL? {
        if let value = ProcessInfo.processInfo.environment["DSH_RUNTIME_UPDATE_URL"], let url = URL(string: value) {
            return url
        }
        if let value = Bundle.main.object(forInfoDictionaryKey: "DSHRuntimeUpdateURL") as? String,
           !value.isEmpty, let url = URL(string: value) { return url }
        let local = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/DeepSeek Harness/runtime-update.json")
        return FileManager.default.fileExists(atPath: local.path) ? local : nil
    }
}

private struct HarnessWindowView: View {
    @ObservedObject var controller: HarnessHostController

    var body: some View {
        Group {
            switch controller.state {
            case .ready(let url):
                HarnessWebView(
                    url: url,
                    deepLinks: controller.pendingDeepLinks,
                    onDeepLinksDelivered: { ids in
                        Task { @MainActor in controller.acknowledgeDeepLinks(ids) }
                    },
                    onFileDropIssue: { message in
                        controller.infoHandler?("文件未添加", message)
                    }
                )
            case .starting: ProgressView("正在启动 DeepSeek Harness…").controlSize(.regular)
            case .failed(let message):
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 32)).foregroundStyle(.orange)
                    Text("无法打开 DeepSeek Harness").font(.title2.weight(.semibold))
                    Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("重试") { controller.start() }.keyboardShortcut(.defaultAction)
                }
                .padding(32)
                .frame(maxWidth: 460)
            case .stopped:
                Label("Harness 已停止", systemImage: "stop.circle").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private final class HarnessWKWebView: WKWebView {
    var onFileDrop: (([URL]) -> Void)?
    var onFileDropIssue: ((String) -> Void)?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        onFileDrop?(urls)
        return true
    }
}

private struct HarnessWebView: NSViewRepresentable {
    let url: URL
    let deepLinks: [HarnessDeepLinkEvent]
    let onDeepLinksDelivered: ([String]) -> Void
    let onFileDropIssue: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> HarnessWKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: HarnessWebCompatScript.anchorFallback,
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
        )
        let view = HarnessWKWebView(frame: .zero, configuration: configuration)
        view.allowsBackForwardNavigationGestures = true
        view.uiDelegate = context.coordinator
        view.navigationDelegate = context.coordinator
        view.onFileDrop = { [weak view] urls in view?.injectFiles(urls) }
        view.onFileDropIssue = onFileDropIssue
        let coordinator = context.coordinator
        coordinator.webView = view
        coordinator.onDelivered = onDeepLinksDelivered
        coordinator.loadedURL = url
        view.load(URLRequest(url: url))
        coordinator.receive(deepLinks)
        return view
    }

    func updateNSView(_ view: HarnessWKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onDelivered = onDeepLinksDelivered
        view.onFileDropIssue = onFileDropIssue
        if coordinator.loadedURL != url {
            coordinator.loadedURL = url
            view.load(URLRequest(url: url))
        }
        coordinator.receive(deepLinks)
    }

    final class Coordinator: NSObject, WKUIDelegate, WKNavigationDelegate {
        weak var webView: HarnessWKWebView?
        var onDelivered: (([String]) -> Void)?
        var loadedURL: URL?
        private var deepLinks = HarnessDeepLinkQueue()

        func receive(_ events: [HarnessDeepLinkEvent]) {
            for event in events { _ = deepLinks.enqueue(event) }
            deliver(deepLinks.drainIfReady())
        }

        private func deliver(_ events: [HarnessDeepLinkEvent]) {
            guard !events.isEmpty, let webView else { return }
            let payload: [[String: String]] = events.map {
                ["id": $0.id, "url": $0.url.absoluteString, "scheme": $0.url.scheme ?? ""]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else {
                deepLinks.restore(events)
                return
            }
            let script = """
            (() => {
              const events = \(json);
              window.__DSH_DEEP_LINKS__ = window.__DSH_DEEP_LINKS__ || [];
              for (const event of events) {
                window.__DSH_DEEP_LINKS__.push(event);
                window.dispatchEvent(new CustomEvent('dsh-deep-link', { detail: event }));
              }
              return events.length;
            })();
            """
            webView.evaluateJavaScript(script) { [weak self] _, error in
                guard let self else { return }
                if error != nil {
                    // A navigation may have replaced the document mid-flight; keep the
                    // events buffered and retry after the next didFinish.
                    self.deepLinks.markNotReady()
                    self.deepLinks.restore(events)
                    return
                }
                self.onDelivered?(events.map(\.id))
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            deepLinks.markNotReady()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.evaluateJavaScript("window.__DSH_NATIVE_SHELL__ = true;")
            deliver(deepLinks.markReady())
        }

        func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                     initiatedByFrame frame: WKFrameInfo,
                     completionHandler: @escaping ([URL]?) -> Void) {
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
            panel.begin { response in completionHandler(response == .OK ? panel.urls : nil) }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            let scheme = url.scheme?.lowercased() ?? ""
            if ["http", "https"].contains(scheme), url.host == "127.0.0.1" || url.host == "localhost" {
                decisionHandler(.allow)
            } else if ["http", "https"].contains(scheme) && navigationAction.navigationType == .linkActivated {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
            } else if ["dsh", "deepseek-harness"].contains(scheme) {
                receive([HarnessDeepLinkEvent(url: url)])
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}

private extension HarnessWKWebView {
    func injectFiles(_ urls: [URL]) {
        let selection = HarnessFileDropValidator.validate(urls)
        var payload: [[String: String]] = []
        var readFailures: [String] = []

        for url in selection.accepted {
            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                guard data.count <= HarnessFileDropValidator.maxFileBytes else {
                    readFailures.append("- \(url.lastPathComponent)：文件超过 25 MB 上限。")
                    continue
                }
                payload.append([
                    "name": url.lastPathComponent,
                    "type": UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream",
                    "base64": data.base64EncodedString(),
                ])
            } catch {
                readFailures.append("- \(url.lastPathComponent)：无法读取文件。")
            }
        }

        var issueLines: [String] = []
        if let rejected = selection.rejectedSummary { issueLines.append(rejected) }
        if !readFailures.isEmpty { issueLines.append(readFailures.joined(separator: "\n")) }
        if !issueLines.isEmpty {
            onFileDropIssue?(issueLines.joined(separator: "\n"))
        }
        guard !payload.isEmpty else { return }

        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else {
            onFileDropIssue?("无法准备拖入的文件，请使用附件按钮重试。")
            return
        }
        evaluateJavaScript("""
        (() => {
          const payload = \(json);
          const dispatchFallback = () => {
            window.dispatchEvent(new CustomEvent('dsh-native-file-drop', {detail: payload.map(x => x.name)}));
          };
          const candidates = Array.from(document.querySelectorAll('input[type=file]'))
            .filter(input => !input.disabled);
          const active = document.activeElement;
          const modal = document.querySelector('[role="dialog"][aria-modal="true"]');
          let pool = candidates;
          if (modal) {
            const insideModal = candidates.filter(input => modal.contains(input));
            if (insideModal.length === 0) {
              dispatchFallback();
              return false;
            }
            pool = insideModal;
          }
          if (payload.length > 1) {
            const multiple = pool.filter(input => input.multiple);
            if (multiple.length > 0) pool = multiple;
          }
          const input = (active && active.matches?.('input[type=file]') && pool.includes(active))
            ? active
            : (pool.find(input => input.closest('[data-composer-card]')) || pool[0]);
          if (!input) {
            dispatchFallback();
            return false;
          }
          const transfer = new DataTransfer();
          for (const item of payload) {
            const binary = atob(item.base64);
            const bytes = new Uint8Array(binary.length);
            for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
            transfer.items.add(new File([bytes], item.name, {type: item.type}));
          }
          input.files = transfer.files;
          input.dispatchEvent(new Event('input', {bubbles: true}));
          input.dispatchEvent(new Event('change', {bubbles: true}));
          return true;
        })();
        """) { [weak self] result, error in
            if error != nil {
                self?.onFileDropIssue?("文件未能传递给 Harness 界面，请使用附件按钮重试。")
            } else if let accepted = result as? Bool, accepted == false {
                self?.onFileDropIssue?("当前 Harness 页面没有找到文件输入框，已发送 dsh-native-file-drop 事件。")
            }
        }
    }
}
