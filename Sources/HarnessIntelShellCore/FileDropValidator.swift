import Foundation

public struct HarnessFileDropRejection: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case directory
        case tooLarge
        case tooMany
        case notAFile
        case unreadable
    }

    public let url: URL
    public let reason: Reason

    public var message: String {
        switch reason {
        case .directory:
            return "目录暂不支持拖入，请选择目录内的具体文件。"
        case .tooLarge:
            return "文件超过 25 MB 上限。"
        case .tooMany:
            return "一次最多添加 8 个文件。"
        case .notAFile:
            return "不是可读取的本地文件。"
        case .unreadable:
            return "无法读取文件信息。"
        }
    }
}

public struct HarnessFileDropSelection: Equatable, Sendable {
    public let accepted: [URL]
    public let rejected: [HarnessFileDropRejection]

    public var rejectedSummary: String? {
        guard !rejected.isEmpty else { return nil }
        return rejected.map { "- \($0.url.lastPathComponent)：\($0.message)" }.joined(separator: "\n")
    }
}

public enum HarnessFileDropValidator {
    public static let maxFiles = 8
    public static let maxFileBytes = 25 * 1024 * 1024

    public static func validate(_ urls: [URL], fileManager: FileManager = .default) -> HarnessFileDropSelection {
        var accepted: [URL] = []
        var rejected: [HarnessFileDropRejection] = []

        for (index, url) in urls.enumerated() {
            guard index < maxFiles else {
                rejected.append(HarnessFileDropRejection(url: url, reason: .tooMany))
                continue
            }
            guard url.isFileURL else {
                rejected.append(HarnessFileDropRejection(url: url, reason: .notAFile))
                continue
            }
            var isDirectory: ObjCBool = false
            let exists = fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory)
            if exists && isDirectory.boolValue {
                rejected.append(HarnessFileDropRejection(url: url, reason: .directory))
                continue
            }
            guard exists else {
                rejected.append(HarnessFileDropRejection(url: url, reason: .notAFile))
                continue
            }
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                if values.isRegularFile == false {
                    rejected.append(HarnessFileDropRejection(url: url, reason: .notAFile))
                    continue
                }
                if let size = values.fileSize, size > maxFileBytes {
                    rejected.append(HarnessFileDropRejection(url: url, reason: .tooLarge))
                    continue
                }
            } catch {
                rejected.append(HarnessFileDropRejection(url: url, reason: .unreadable))
                continue
            }
            accepted.append(url)
        }

        return HarnessFileDropSelection(accepted: accepted, rejected: rejected)
    }
}
