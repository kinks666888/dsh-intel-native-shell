import Foundation

public struct HarnessDeepLinkEvent: Equatable, Sendable, Identifiable {
    public let id: String
    public let url: URL

    public init(id: String = UUID().uuidString, url: URL) {
        self.id = id
        self.url = url
    }
}

/// Buffers deep links until the WebView has finished loading the Harness UI.
/// Events are keyed by UUID so repeated opens of the same URL are delivered
/// separately, while re-delivery of the exact same event by SwiftUI is ignored.
public struct HarnessDeepLinkQueue: Sendable {
    public private(set) var isReady = false
    private var pending: [HarnessDeepLinkEvent] = []
    private var knownIDs: Set<String> = []

    public init() {}

    public var pendingCount: Int { pending.count }

    /// Returns false when this exact event ID has already been enqueued.
    @discardableResult
    public mutating func enqueue(_ event: HarnessDeepLinkEvent) -> Bool {
        guard !knownIDs.contains(event.id) else { return false }
        knownIDs.insert(event.id)
        pending.append(event)
        return true
    }

    /// Marks the page as ready and returns everything currently buffered.
    public mutating func markReady() -> [HarnessDeepLinkEvent] {
        isReady = true
        return drainPending()
    }

    /// Called when a new navigation starts; events stay queued until `didFinish`.
    public mutating func markNotReady() {
        isReady = false
    }

    public mutating func drainIfReady() -> [HarnessDeepLinkEvent] {
        guard isReady else { return [] }
        return drainPending()
    }

    /// Puts already-known events back at the front of the buffer after a failed
    /// JavaScript delivery. Keeps the original IDs so they are still deduplicated.
    public mutating func restore(_ events: [HarnessDeepLinkEvent]) {
        let existing = Set(pending.map(\.id))
        let restored = events.filter { !existing.contains($0.id) }
        pending.insert(contentsOf: restored, at: 0)
    }

    private mutating func drainPending() -> [HarnessDeepLinkEvent] {
        let events = pending
        pending.removeAll()
        return events
    }
}
