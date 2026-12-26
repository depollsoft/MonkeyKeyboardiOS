import Foundation
import Security

enum ProPlan: String, CaseIterable, Codable, Sendable {
    case annual, monthly, lifetime

    var productID: String { "xyz.depollsoft.monkeykeyboard.pro." + rawValue }
}

/// The app is the sole writer. No receipt, account identifiers, or typing data cross processes.
struct ProAccess: Codable, Equatable, Sendable {
    let plan: ProPlan
    let expiration: Date?

    func isActive(at date: Date) -> Bool {
        plan == .lifetime || (expiration.map { $0 > date } ?? false)
    }

    static func current(from purchases: [ProAccess], at date: Date = .now) -> ProAccess? {
        let active = purchases.filter { $0.isActive(at: date) }
        return active.first { $0.plan == .lifetime }
            ?? active.max { ($0.expiration ?? .distantPast) < ($1.expiration ?? .distantPast) }
    }
}

/// Concurrent StoreKit callers need the result of the newest access check.
/// Only one caller commits that result, including when saving it fails.
@MainActor
final class ProAccessRefresh {
    private var revision = 0
    private var result: Bool?

    func run(read: () async -> ProAccess?, save: (ProAccess?) -> Bool) async -> Bool {
        guard !Task.isCancelled else { return false }
        revision += 1
        result = nil
        while !Task.isCancelled {
            let request = revision
            let access = await read()
            guard !Task.isCancelled else { return false }
            if let result { return result }
            // Retry a stale read against the latest revision without invalidating
            // other callers' retries. The newer caller may itself be cancelled.
            guard request == revision else { continue }
            let saved = save(access)
            result = saved
            return saved
        }
        return false
    }
}

enum SharedProAccess {
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "xyz.depollsoft.monkeykeyboard.pro",
            kSecAttrAccount as String: "access"
        ]
    }

    static func read() -> ProAccess? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(ProAccess.self, from: data)
    }

    static func save(_ access: ProAccess?) -> Bool {
        guard let access else {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        guard let data = try? JSONEncoder().encode(access) else { return false }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
}
