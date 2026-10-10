//
//  SophonKeychain.swift
//  SophonCore
//
//  Minimal Keychain wrapper for securely storing API keys. The account string
//  is caller-supplied so each app keeps its existing Keychain item.
//
//  Items are keyed by account only (no kSecAttrService): the consuming apps'
//  pre-package items were stored that way, and adding a service attribute would
//  orphan them. Keep account strings reverse-DNS unique per app. Reads and
//  deletes match both synchronizable and local items, so a key an app once
//  stored in iCloud Keychain is still found and can still be removed. A save
//  updates the item it finds, the local one first, and creates a local one
//  (`WhenUnlockedThisDeviceOnly`) when there is none; a read returns the
//  local item when both kinds exist.
//
//  On macOS outside Mac Catalyst the item lives in the login keychain, which
//  has no accessibility classes: the attribute is accepted and not applied.
//

import Foundation
import Security

/// Stores API keys in the Keychain, one item per account string.
public enum SophonKeychain {
    // MARK: - Public API

    /// Store `value` under `account`, updating an existing item in place (no
    /// delete-then-add window in which a crash could lose the key).
    public static func save(account: String, value: String) throws {
        try save(account: account, value: value, backend: .system)
    }

    /// The stored value, or nil when no item exists. Throws
    /// `KeychainError.loadFailed` when the Keychain refused the read (for
    /// example `errSecInteractionNotAllowed` on a locked device).
    public static func read(account: String) throws -> String? {
        try read(account: account, backend: .system)
    }

    /// `read(account:)` with read failures folded into nil.
    @available(*, deprecated, message: "Use read(account:), which tells a locked Keychain from a missing item")
    public static func load(account: String) -> String? {
        (try? read(account: account)) ?? nil
    }

    /// Remove the item. Returns true when it is gone (removed or never there),
    /// false when the Keychain refused the delete.
    @discardableResult
    public static func delete(account: String) -> Bool {
        delete(account: account, backend: .system)
    }

    // MARK: - Backend-Driven Implementation

    static func save(account: String, value: String, backend: SecItemBackend) throws {
        let data = Data(value.utf8)
        guard !data.isEmpty else { throw KeychainError.emptyValue }

        let valueOnly: [String: Any] = [kSecValueData as String: data]
        var localAttributes = valueOnly
        localAttributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        // The local item first, with the device-only accessibility. With no
        // local item, the account's synchronizable one (if any) gets the new
        // value only: a "ThisDeviceOnly" class is not valid on an item that syncs.
        var status = backend.update(localQuery(account: account), localAttributes)
        if status == errSecItemNotFound {
            status = backend.update(anyQuery(account: account), valueOnly)
        }
        if status == errSecItemNotFound {
            var addQuery = localQuery(account: account)
            addQuery.merge(localAttributes) { _, new in new }
            status = backend.add(addQuery)
            // Another save created the item between the lookup and the add.
            if status == errSecDuplicateItem {
                status = backend.update(localQuery(account: account), valueOnly)
            }
        }
        guard status == errSecSuccess else {
            throw KeychainError.saveFailed(status)
        }
    }

    static func read(account: String, backend: SecItemBackend) throws -> String? {
        // The local item first: it is the one a save writes, and with a
        // synchronizable twin beside it a single "any" match could be either.
        var (status, data) = backend.copyMatching(readQuery(localQuery(account: account)))
        if status == errSecItemNotFound {
            (status, data) = backend.copyMatching(readQuery(anyQuery(account: account)))
        }
        switch status {
        case errSecSuccess:
            return data.flatMap { String(data: $0, encoding: .utf8) }
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.loadFailed(status)
        }
    }

    static func delete(account: String, backend: SecItemBackend) -> Bool {
        let status = backend.delete(anyQuery(account: account))
        return status == errSecSuccess || status == errSecItemNotFound
    }

    // MARK: - Helpers

    /// Matches the account's local item. No synchronizable attribute at all:
    /// that is the form every host answers, entitled to iCloud Keychain or not.
    static func localQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
        ]
    }

    /// Matches the account's item whether or not it is synchronizable.
    static func anyQuery(account: String) -> [String: Any] {
        var query = localQuery(account: account)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        return query
    }

    private static func readQuery(_ query: [String: Any]) -> [String: Any] {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return query
    }

    // MARK: - Errors

    /// Why a Keychain call failed, with copy in the package's four locales.
    public enum KeychainError: LocalizedError, Equatable {
        /// Nothing to store after trimming.
        case emptyValue
        /// The Keychain refused the write; the value is the `OSStatus`.
        case saveFailed(OSStatus)
        /// The Keychain refused the read; the value is the `OSStatus`.
        case loadFailed(OSStatus)

        public var errorDescription: String? {
            switch self {
            case .emptyValue:
                String(localized: "llm.error.keychainEmptyValue", bundle: .module)
            case let .saveFailed(status):
                String(format: String(localized: "llm.error.keychainSaveFailed", bundle: .module), status)
            case let .loadFailed(status):
                String(format: String(localized: "llm.error.keychainLoadFailed", bundle: .module), status)
            }
        }
    }
}

/// The four Security calls the wrapper makes, so tests can drive its logic
/// (query contents, update-then-add order, status mapping) against a fake:
/// the test hosts are not entitled to the real Keychain.
struct SecItemBackend {
    var add: @Sendable (_ attributes: [String: Any]) -> OSStatus
    var update: @Sendable (_ query: [String: Any], _ attributes: [String: Any]) -> OSStatus
    var copyMatching: @Sendable (_ query: [String: Any]) -> (OSStatus, Data?)
    var delete: @Sendable (_ query: [String: Any]) -> OSStatus

    static let system = Self(
        add: { SecItemAdd($0 as CFDictionary, nil) },
        update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
        copyMatching: { query in
            var result: AnyObject?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            return (status, result as? Data)
        },
        delete: { SecItemDelete($0 as CFDictionary) }
    )
}
