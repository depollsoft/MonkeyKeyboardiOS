import Foundation

extension Data.WritingOptions {
    /// For caches of what the person typed or copied: unreadable while the device is locked.
    /// Only unit tests run in Mac Catalyst, where macOS refuses to create such files while the
    /// screen is locked, so tests there use the default protection.
    static var protectedCache: Data.WritingOptions {
        #if targetEnvironment(macCatalyst)
        .atomic
        #else
        [.atomic, .completeFileProtection]
        #endif
    }
}

/// A local, non-backed-up file exists only while history is on. Deleting it
/// erases all clips. A system cache purge also returns history to off.
struct ClipboardHistory {
    static let limit = 20
    static let byteLimit = 4096
    private let url: URL

    private struct State: Codable, Equatable {
        var items = [String]()
        // Keep the change count even after Clear, so reopening the keyboard
        // doesn't bring back the clip the user just removed.
        var changeCount: Int?
        // The copy at `changeCount` gave no text, for example because paste permission
        // was denied. Pasting that copy can still save it.
        var unread: Bool?

        mutating func add(_ text: String) {
            guard text.utf8.count <= ClipboardHistory.byteLimit,
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            items.removeAll { $0 == text }
            items.insert(text, at: 0)
            if items.count > ClipboardHistory.limit { items.removeLast() }
        }
    }

    init(url: URL = URL.cachesDirectory.appending(path: "ClipboardHistory.json")) {
        self.url = url
    }

    var enabled: Bool { FileManager.default.fileExists(atPath: url.path) }

    func clips() throws -> [String] {
        try read()?.items ?? []
    }

    func setEnabled(_ enabled: Bool) throws {
        guard enabled != self.enabled else { return }
        if enabled {
            try write(State())
        } else {
            try FileManager.default.removeItem(at: url)
        }
    }

    @discardableResult
    func capture(changeCount: Int, readText: () -> String?) throws -> Bool {
        guard var state = try read(), state.changeCount != changeCount else { return false }
        state.changeCount = changeCount
        let text = readText()
        state.unread = text == nil
        if let text { state.add(text) }
        try write(state)
        return true
    }

    /// Returns a handler that saves pasted text once it loads, or nil if this copy was already
    /// saved. If history changes first, the handler does nothing, so a slow paste can't rewind
    /// the change count or bring back a cleared clip.
    func beginPaste(changeCount: Int) -> ((String) throws -> Void)? {
        guard let start = try? read(), start.changeCount != changeCount || start.unread == true else { return nil }
        return { text in
            guard var state = try read(), state == start else { return }
            state.changeCount = changeCount
            state.unread = false
            state.add(text)
            try write(state)
        }
    }

    func remove(_ text: String) throws {
        guard var state = try read() else { return }
        state.items.removeAll { $0 == text }
        try write(state)
    }

    func clear() throws {
        guard var state = try read() else { return }
        state.items.removeAll()
        try write(state)
    }

    private func read() throws -> State? {
        guard enabled else { return nil }
        return try JSONDecoder().decode(State.self, from: Data(contentsOf: url))
    }

    private func write(_ state: State) throws {
        try JSONEncoder().encode(state).write(to: url, options: .protectedCache)
    }
}
