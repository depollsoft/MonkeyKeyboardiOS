import Contacts
import Foundation

/// Finds addresses for the email layout. Everything stays in memory on this device.
struct EmailSuggester: Sendable {
    struct Contact: Equatable, Sendable {
        let name: String
        let email: String
    }

    struct Suggestion: Equatable {
        /// Shown in the bar. A domain leaves out the part already typed before "@".
        let title: String
        /// Replaces `typed`.
        let address: String
        let accessibilityLabel: String
        let isDomain: Bool
    }

    private struct Entry: Sendable {
        let contact: Contact
        /// Without accents, for matching only: "müller.de" and "muller.de" are different domains.
        let searchEmail: String
        let nameWords: [String]
        let localParts: [String]
    }

    static let commonDomains = ["gmail.com", "icloud.com", "outlook.com", "yahoo.com", "hotmail.com"]
    private static let separators: Set<Character> = [",", ";", "<", "\n"]
    private let entries: [Entry]
    private let domains: [String]

    init(contacts: [Contact] = []) {
        var seen = Set<String>()
        var domainCounts = [String: Int]()
        entries = contacts.compactMap { contact in
            let email = contact.email.lowercased()
            let parts = email.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
                  !email.contains(where: \.isWhitespace), seen.insert(email).inserted else { return nil }
            domainCounts[String(parts[1]), default: 0] += 1
            return Entry(contact: contact, searchEmail: Self.fold(email), nameWords: Self.words(in: contact.name),
                         localParts: Self.words(in: String(parts[0])))
        }
        // A domain several contacts share is probably work or school.
        let shared = domainCounts.filter { $0.value > 1 && !Self.commonDomains.contains($0.key) }
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        domains = shared + Self.commonDomains
    }

    /// The address or name being typed, after any earlier recipients.
    static func typed(before: String?) -> String {
        let segment = (before ?? "").reversed().prefix { !separators.contains($0) }.reversed()
        return String(segment.drop(while: \.isWhitespace))
    }

    func suggestions(for typed: String) -> [Suggestion] {
        let query = Self.fold(typed)
        guard !query.isEmpty else { return [] }
        let exact = typed.lowercased()
        // Addresses only match email prefixes. Split a name query once for all contacts.
        let words = entries.isEmpty || query.contains("@") ? [] : Self.words(in: query)
        let people = entries.filter { $0.contact.email.lowercased() != exact }
            .compactMap { entry in rank(entry, query: query, words: words).map { (rank: $0, contact: entry.contact) } }
            .sorted { ($0.rank, $0.contact.name, $0.contact.email) < ($1.rank, $1.contact.name, $1.contact.email) }
            .map { match in
                let name = match.contact.name
                return Suggestion(title: match.contact.email, address: match.contact.email,
                                  accessibilityLabel: "Insert \(match.contact.email)" + (name.isEmpty ? "" : ", \(name)"),
                                  isDomain: false)
            }
        return people.isEmpty ? domainSuggestions(for: typed) : people
    }

    private func rank(_ entry: Entry, query: String, words: [String]) -> Int? {
        if entry.searchEmail.hasPrefix(query) { return 0 }
        guard !words.isEmpty else { return nil }
        // "nora sm" must match a word of the name for each word typed.
        if words.allSatisfy({ word in entry.nameWords.contains { $0.hasPrefix(word) } }) {
            return entry.nameWords.first?.hasPrefix(words[0]) == true ? 1 : 2
        }
        return words.count == 1 && entry.localParts.contains { $0.hasPrefix(query) } ? 3 : nil
    }

    private func domainSuggestions(for typed: String) -> [Suggestion] {
        let parts = typed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !typed.contains(where: \.isWhitespace) else { return [] }
        let start = parts[1].lowercased()
        guard !domains.contains(start) else { return [] }
        return domains.filter { Self.fold($0).hasPrefix(Self.fold(start)) }.map {
            Suggestion(title: "@" + $0, address: "\(parts[0])@\($0)", accessibilityLabel: "Insert \(parts[0])@\($0)",
                       isDomain: true)
        }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func words(in text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}

/// Reads addresses from Contacts after the companion app gets permission. The keyboard never
/// asks: iOS cannot show the prompt over every host app, and typing must not be interrupted.
enum ContactEmails {
    /// Keeps the keyboard extension well inside its memory limit.
    private static let limit = 5000

    static var status: CNAuthorizationStatus { CNContactStore.authorizationStatus(for: .contacts) }

    static var isAllowed: Bool {
        if #available(iOS 18.0, macCatalyst 18.0, *), status == .limited { return true }
        return status == .authorized
    }

    static func requestAccess() async {
        _ = try? await CNContactStore().requestAccess(for: .contacts)
    }

    @concurrent
    static func load() async -> [EmailSuggester.Contact] {
        guard isAllowed else { return [] }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey,
                    CNContactOrganizationNameKey, CNContactEmailAddressesKey]
        let request = CNContactFetchRequest(keysToFetch: keys.map { $0 as CNKeyDescriptor })
        var found = [EmailSuggester.Contact]()
        try? CNContactStore().enumerateContacts(with: request) { contact, stop in
            guard !contact.emailAddresses.isEmpty else { return }
            let personal = [contact.givenName, contact.familyName, contact.nickname].filter { !$0.isEmpty }
            let name = personal.isEmpty ? contact.organizationName : personal.joined(separator: " ")
            found += contact.emailAddresses.map { EmailSuggester.Contact(name: name, email: $0.value as String) }
            if found.count >= limit || Task.isCancelled { stop.pointee = true }
        }
        return found
    }
}
