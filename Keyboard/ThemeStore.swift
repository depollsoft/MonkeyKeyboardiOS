import Foundation
import Observation
import Security

/// Backing store for syncing imported custom themes between the companion app and keyboard extension.
protocol ThemeSharedStore: AnyObject {
    func read() -> ThemeStore.StoredState?
    func write(_ state: ThemeStore.StoredState)
}

/// Persists imported color themes locally and syncs them via the shared keychain access group.
@MainActor
@Observable
final class ThemeStore {
    struct StoredState: Codable, Equatable {
        struct Entry: Codable, Equatable {
            /// Non-nil for a live imported theme, nil for a deletion tombstone.
            let theme: ColorThemeData?
            let updatedAt: Double
        }

        var entries: [String: Entry]
        var clearedAt: Double
        var updatedAt: Double

        static let empty = StoredState(entries: [:], clearedAt: 0, updatedAt: 0)

        var liveThemes: [ColorThemeData] {
            entries.values
                .compactMap(\.theme)
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }

        static func merged(_ lhs: StoredState, _ rhs: StoredState) -> StoredState {
            let clearedAt = max(lhs.clearedAt, rhs.clearedAt)
            var mergedEntries = [String: Entry]()
            let allIDs = Set(lhs.entries.keys).union(rhs.entries.keys)
            for id in allIDs {
                let winner: Entry
                switch (lhs.entries[id], rhs.entries[id]) {
                case let (a?, b?):
                    if a.updatedAt > b.updatedAt {
                        winner = a
                    } else if b.updatedAt > a.updatedAt {
                        winner = b
                    } else {
                        switch (a.theme, b.theme) {
                        case (.some, .none): winner = a
                        case (.none, .some): winner = b
                        default: winner = a
                        }
                    }
                case let (a?, nil):
                    winner = a
                case let (nil, b?):
                    winner = b
                case (nil, nil):
                    continue
                }
                if winner.updatedAt > clearedAt {
                    mergedEntries[id] = winner
                }
            }
            return StoredState(
                entries: mergedEntries,
                clearedAt: clearedAt,
                updatedAt: max(lhs.updatedAt, rhs.updatedAt, clearedAt)
            )
        }
    }

    static let shared = ThemeStore()

    private static let stateKey = "customColorThemesState"

    private let defaults: UserDefaults
    private let sharedStore: ThemeSharedStore?

    private(set) var customThemes: [ColorThemeData] = []
    private(set) var version: Int = 0
    @ObservationIgnored private var state = StoredState.empty

    init(
        defaults: UserDefaults = .standard,
        syncShared: Bool = true,
        sharedStore: ThemeSharedStore? = nil
    ) {
        self.defaults = defaults
        self.sharedStore = sharedStore ?? (syncShared ? KeychainThemeStore() : nil)
        reload()
    }

    var allThemes: [ColorThemeData] {
        ColorThemes.all + customThemes
    }

    func theme(id: String?) -> ColorThemeData? {
        guard let id, !id.isEmpty else { return nil }
        return ColorThemes.theme(id: id, additionalThemes: customThemes)
    }

    func reload() {
        let local = readLocal()
        let resolved: StoredState
        if let shared = sharedStore?.read() {
            let merged = StoredState.merged(local, shared)
            if merged != local {
                writeLocal(merged)
            }
            if merged != shared {
                sharedStore?.write(merged)
            }
            resolved = merged
        } else {
            if !local.entries.isEmpty || local.clearedAt > 0 {
                sharedStore?.write(local)
            }
            resolved = local
        }
        apply(resolved)
    }

    @discardableResult
    func saveCustomTheme(_ theme: ColorThemeData) -> ColorThemeData {
        // Built-in themes never need to be duplicated into the custom store.
        if let builtIn = ColorThemes.theme(id: theme.id),
           ColorThemes.resolveThemeID(theme.id) == theme.id {
            return builtIn
        }
        reload()
        let custom = theme.withCustom(true)
        let now = nextTimestamp()
        var next = state
        next.entries[custom.id] = StoredState.Entry(theme: custom, updatedAt: now)
        next.updatedAt = now
        persist(next)
        apply(next)
        return custom
    }

    func deleteCustomTheme(id: String) {
        reload()
        guard state.entries[id]?.theme != nil else { return }
        let now = nextTimestamp()
        var next = state
        next.entries[id] = StoredState.Entry(theme: nil, updatedAt: now)
        next.updatedAt = now
        persist(next)
        apply(next)
    }

    func removeAllCustomThemes() {
        let now = nextTimestamp()
        let cleared = StoredState(entries: [:], clearedAt: now, updatedAt: now)
        persist(cleared)
        apply(cleared)
    }

    private func nextTimestamp() -> Double {
        let now = Date().timeIntervalSince1970
        return max(now, state.updatedAt + 0.001)
    }

    private func apply(_ next: StoredState) {
        let nextThemes = next.liveThemes
        let changed = nextThemes != customThemes || state != next
        state = next
        customThemes = nextThemes
        if changed {
            version += 1
        }
    }

    private func readLocal() -> StoredState {
        guard let data = defaults.data(forKey: Self.stateKey),
              let decoded = try? JSONDecoder().decode(StoredState.self, from: data) else {
            return .empty
        }
        return decoded
    }

    private func writeLocal(_ next: StoredState) {
        guard let data = try? JSONEncoder().encode(next) else { return }
        defaults.set(data, forKey: Self.stateKey)
    }

    private func persist(_ next: StoredState) {
        writeLocal(next)
        sharedStore?.write(next)
    }
}

private final class KeychainThemeStore: ThemeSharedStore {
    private static let service = "xyz.depollsoft.monkeykeyboard.themes"
    private static let account = "customThemes"

    func read() -> ThemeStore.StoredState? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(ThemeStore.StoredState.self, from: data)
    }

    func write(_ state: ThemeStore.StoredState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery.merge(attributes) { _, new in new }
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }
}
