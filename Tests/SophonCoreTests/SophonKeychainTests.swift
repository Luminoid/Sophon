//
//  SophonKeychainTests.swift
//  SophonCoreTests
//
//  The Keychain wrapper's logic against a fake backend: query contents, the
//  update-then-add order, and status mapping. The test hosts are not entitled
//  to the real Keychain, and tests must never write to it.
//

import Foundation
import Security
import Testing
@testable import SophonCore

/// Records every call and answers from a script, one status per call kind.
private final class FakeKeychain: @unchecked Sendable {
    enum Call: Equatable {
        case add
        case update(synchronizable: String)
        case copyMatching
        case delete
    }

    private let lock = NSLock()
    private var recordedCalls: [Call] = []
    private var recordedQueries: [[String: Any]] = []
    private var recordedAttributes: [[String: Any]] = []
    private var updateStatuses: [OSStatus]
    private let addStatus: OSStatus
    private var copyResults: [(OSStatus, Data?)]
    private let deleteStatus: OSStatus

    /// `copyResults` answers the reads in order; past its end a read finds nothing.
    init(
        updateStatuses: [OSStatus] = [errSecSuccess],
        addStatus: OSStatus = errSecSuccess,
        copyResults: [(OSStatus, Data?)] = [],
        deleteStatus: OSStatus = errSecSuccess
    ) {
        self.updateStatuses = updateStatuses
        self.addStatus = addStatus
        self.copyResults = copyResults
        self.deleteStatus = deleteStatus
    }

    var calls: [Call] { lock.withLock { recordedCalls } }
    var queries: [[String: Any]] { lock.withLock { recordedQueries } }
    var attributes: [[String: Any]] { lock.withLock { recordedAttributes } }

    var backend: SecItemBackend {
        SecItemBackend(
            add: { [self] attributes in
                lock.withLock {
                    recordedCalls.append(.add)
                    recordedAttributes.append(attributes)
                }
                return addStatus
            },
            update: { [self] query, attributes in
                lock.withLock {
                    recordedCalls.append(.update(synchronizable: Self.synchronizable(in: query)))
                    recordedQueries.append(query)
                    recordedAttributes.append(attributes)
                    return updateStatuses.isEmpty ? errSecItemNotFound : updateStatuses.removeFirst()
                }
            },
            copyMatching: { [self] query in
                lock.withLock {
                    recordedCalls.append(.copyMatching)
                    recordedQueries.append(query)
                    return copyResults.isEmpty ? (errSecItemNotFound, nil) : copyResults.removeFirst()
                }
            },
            delete: { [self] query in
                lock.withLock {
                    recordedCalls.append(.delete)
                    recordedQueries.append(query)
                }
                return deleteStatus
            }
        )
    }

    private static func synchronizable(in query: [String: Any]) -> String {
        guard let value = query[kSecAttrSynchronizable as String] else { return "local" }
        return (value as? String) == (kSecAttrSynchronizableAny as String) ? "any" : "other"
    }
}

struct SophonKeychainTests {
    private static let account = "com.sophon.tests.fakeAPIKey"

    // MARK: - Save

    @Test
    func `Save updates the local item in place, with the device-only class`() throws {
        let keychain = FakeKeychain(updateStatuses: [errSecSuccess])
        try SophonKeychain.save(account: Self.account, value: "secret", backend: keychain.backend)

        #expect(keychain.calls == [.update(synchronizable: "local")])
        let query = try #require(keychain.queries.first)
        #expect(query[kSecAttrAccount as String] as? String == Self.account)
        #expect(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
        #expect(query[kSecAttrService as String] == nil, "items are keyed by account only")
        #expect(query[kSecAttrSynchronizable as String] == nil)

        let attributes = try #require(keychain.attributes.first)
        #expect(attributes[kSecValueData as String] as? Data == Data("secret".utf8))
        #expect(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
    }

    @Test
    func `With no local item, a synchronizable one gets the new value only`() throws {
        let keychain = FakeKeychain(updateStatuses: [errSecItemNotFound, errSecSuccess])
        try SophonKeychain.save(account: Self.account, value: "secret", backend: keychain.backend)

        #expect(keychain.calls == [.update(synchronizable: "local"), .update(synchronizable: "any")])
        let synced = try #require(keychain.attributes.last)
        #expect(synced[kSecValueData as String] as? Data == Data("secret".utf8))
        #expect(synced[kSecAttrAccessible as String] == nil, "a device-only class is not valid on an item that syncs")
    }

    @Test
    func `With no item at all, save adds a local one`() throws {
        let keychain = FakeKeychain(updateStatuses: [errSecItemNotFound, errSecItemNotFound])
        try SophonKeychain.save(account: Self.account, value: "secret", backend: keychain.backend)

        #expect(keychain.calls == [.update(synchronizable: "local"), .update(synchronizable: "any"), .add])
        let added = try #require(keychain.attributes.last)
        #expect(added[kSecAttrAccount as String] as? String == Self.account)
        #expect(added[kSecValueData as String] as? Data == Data("secret".utf8))
        #expect(added[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        #expect(added[kSecAttrSynchronizable as String] == nil, "new items are always local")
    }

    @Test
    func `A save that loses the race to another save updates what that one created`() throws {
        let keychain = FakeKeychain(updateStatuses: [errSecItemNotFound, errSecItemNotFound, errSecSuccess], addStatus: errSecDuplicateItem)
        try SophonKeychain.save(account: Self.account, value: "secret", backend: keychain.backend)
        #expect(keychain.calls == [.update(synchronizable: "local"), .update(synchronizable: "any"), .add, .update(synchronizable: "local")])
    }

    @Test
    func `A refused save throws the status, and an empty value never reaches the Keychain`() {
        let refused = FakeKeychain(updateStatuses: [errSecInteractionNotAllowed])
        #expect(throws: SophonKeychain.KeychainError.saveFailed(errSecInteractionNotAllowed)) {
            try SophonKeychain.save(account: Self.account, value: "secret", backend: refused.backend)
        }

        let untouched = FakeKeychain()
        #expect(throws: SophonKeychain.KeychainError.emptyValue) {
            try SophonKeychain.save(account: Self.account, value: "", backend: untouched.backend)
        }
        #expect(untouched.calls.isEmpty)
    }

    // MARK: - Read and Delete

    @Test
    func `Read returns the local item, the one a save writes`() throws {
        let keychain = FakeKeychain(copyResults: [(errSecSuccess, Data("local".utf8)), (errSecSuccess, Data("synced".utf8))])
        #expect(try SophonKeychain.read(account: Self.account, backend: keychain.backend) == "local")
        #expect(keychain.calls == [.copyMatching], "with a local item there is no second lookup")

        let query = try #require(keychain.queries.first)
        #expect(query[kSecAttrSynchronizable as String] == nil, "the local form names no synchronizable attribute")
        #expect(query[kSecMatchLimit as String] as? String == kSecMatchLimitOne as String)
        #expect(query[kSecReturnData as String] as? Bool == true)
    }

    @Test
    func `Without a local item, read finds the synchronizable one`() throws {
        let keychain = FakeKeychain(copyResults: [(errSecItemNotFound, nil), (errSecSuccess, Data("synced".utf8))])
        #expect(try SophonKeychain.read(account: Self.account, backend: keychain.backend) == "synced")
        #expect(keychain.calls == [.copyMatching, .copyMatching])

        let query = try #require(keychain.queries.last)
        #expect(query[kSecAttrSynchronizable as String] as? String == kSecAttrSynchronizableAny as String)
        #expect(query[kSecMatchLimit as String] as? String == kSecMatchLimitOne as String)
        #expect(query[kSecReturnData as String] as? Bool == true)
    }

    @Test
    func `A missing item reads as nil, a refusal throws its status`() throws {
        let missing = FakeKeychain()
        #expect(try SophonKeychain.read(account: Self.account, backend: missing.backend) == nil)
        #expect(missing.calls == [.copyMatching, .copyMatching])

        let locked = FakeKeychain(copyResults: [(errSecInteractionNotAllowed, nil)])
        #expect(throws: SophonKeychain.KeychainError.loadFailed(errSecInteractionNotAllowed)) {
            _ = try SophonKeychain.read(account: Self.account, backend: locked.backend)
        }
        #expect(locked.calls == [.copyMatching], "a refusal is not a reason to look elsewhere")

        let lockedTwin = FakeKeychain(copyResults: [(errSecItemNotFound, nil), (errSecInteractionNotAllowed, nil)])
        #expect(throws: SophonKeychain.KeychainError.loadFailed(errSecInteractionNotAllowed)) {
            _ = try SophonKeychain.read(account: Self.account, backend: lockedTwin.backend)
        }
    }

    @Test
    func `Delete counts a missing item as gone and reports a refusal`() throws {
        let removed = FakeKeychain(deleteStatus: errSecSuccess)
        #expect(SophonKeychain.delete(account: Self.account, backend: removed.backend))
        let query = try #require(removed.queries.first)
        #expect(query[kSecAttrSynchronizable as String] as? String == kSecAttrSynchronizableAny as String)

        #expect(SophonKeychain.delete(account: Self.account, backend: FakeKeychain(deleteStatus: errSecItemNotFound).backend))
        #expect(!SophonKeychain.delete(account: Self.account, backend: FakeKeychain(deleteStatus: errSecInteractionNotAllowed).backend))
    }
}
