import Foundation

public enum HarnessCLIInstallation: Equatable, Sendable {
    case notInstalled
    case managed(URL)
    case foreign(URL)
}

public enum HarnessCLIInstaller {
    public static let marker = "# Installed by DeepSeek Harness Intel Shell"
    public static let bundleIdentifier = "com.deepseek.harness.intel-shell"

    public static func state(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                             fileManager: FileManager = .default) -> HarnessCLIInstallation {
        let destination = home.appendingPathComponent(".local/bin/dsh")
        guard fileManager.fileExists(atPath: destination.path) else { return .notInstalled }
        guard let existing = try? String(contentsOf: destination, encoding: .utf8),
              existing.contains(marker) else {
            return .foreign(destination)
        }
        return .managed(destination)
    }

    public static func remove(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                              fileManager: FileManager = .default) throws {
        switch state(home: home, fileManager: fileManager) {
        case .notInstalled:
            return
        case .foreign(let url):
            throw NSError(domain: "HarnessCLIInstaller", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "已有非 Harness 安装的 dsh，未删除：\(url.path)"
            ])
        case .managed(let url):
            try fileManager.removeItem(at: url)
        }
    }

    public static func install(appBundleURL: URL,
                               home: URL = FileManager.default.homeDirectoryForCurrentUser,
                               fileManager: FileManager = .default) throws -> URL {
        let directory = home.appendingPathComponent(".local/bin", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("dsh")
        if fileManager.fileExists(atPath: destination.path) {
            let existing = try String(contentsOf: destination, encoding: .utf8)
            guard existing.contains(marker) else {
                throw NSError(domain: "HarnessCLIInstaller", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "已有非 Harness 安装的 dsh，未覆盖：\(destination.path)"
                ])
            }
        }

        let script = wrapperScript(appBundleURL: appBundleURL)
        let temporary = directory.appendingPathComponent(".dsh.tmp.\(UUID().uuidString)")
        try script.write(to: temporary, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temporary.path)
        if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
        try fileManager.moveItem(at: temporary, to: destination)
        return destination
    }

    /// Generates a portable wrapper. The app bundle used at install time is preferred, but
    /// the wrapper keeps looking in common locations (and Spotlight) so moving the App
    /// later does not break an already installed CLI.
    public static func wrapperScript(appBundleURL: URL) -> String {
        let bundle = shellQuote(appBundleURL.path)
        return """
#!/bin/sh
\(marker)
INSTALLED_APP_DIR=\(bundle)
DSH_BUNDLE_ID=\(shellQuote(bundleIdentifier))

runtime_ready() {
  candidate="$1"
  [ -n "$candidate" ] || return 1
  [ -x "$candidate/Contents/Resources/Runtime/node" ] || return 1
  [ -f "$candidate/Contents/Resources/Runtime/dsh/lib/bin.js" ] && return 0
  [ -f "$candidate/Contents/Resources/Runtime/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js" ] && return 0
  return 1
}

find_app_dir() {
  for candidate in "$INSTALLED_APP_DIR" \\
    "/Applications/DeepSeek Harness.app" \\
    "$HOME/Applications/DeepSeek Harness.app" \\
    "$HOME/Desktop/DeepSeek Harness.app"; do
    if runtime_ready "$candidate"; then
      printf '%s\\n' "$candidate"
      return 0
    fi
  done

  if command -v mdfind >/dev/null 2>&1; then
    mdfind "kMDItemCFBundleIdentifier == '$DSH_BUNDLE_ID'" 2>/dev/null | while IFS= read -r candidate; do
      if runtime_ready "$candidate"; then
        printf '%s\\n' "$candidate"
        break
      fi
    done
    return 0
  fi
  return 1
}

APP_DIR="$(find_app_dir)"
if [ -z "$APP_DIR" ]; then
  echo "DeepSeek Harness App runtime is missing. Move DeepSeek Harness.app to /Applications or ~/Applications, or reinstall the app." >&2
  exit 1
fi

NODE="$APP_DIR/Contents/Resources/Runtime/node"
ENTRY="$APP_DIR/Contents/Resources/Runtime/dsh/lib/bin.js"
if [ ! -f "$ENTRY" ]; then
  ENTRY="$APP_DIR/Contents/Resources/Runtime/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js"
fi
if [ ! -x "$NODE" ] || [ ! -f "$ENTRY" ]; then
  echo "DeepSeek Harness App runtime is missing: $APP_DIR" >&2
  exit 1
fi
export DSH_HOME="${DSH_HOME:-$HOME/.dsh}"
export DSH_TELEMETRY_DISABLED="${DSH_TELEMETRY_DISABLED:-1}"
exec "$NODE" "$ENTRY" "$@"
"""
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
