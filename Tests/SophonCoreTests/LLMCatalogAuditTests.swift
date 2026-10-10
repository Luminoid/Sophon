//
//  LLMCatalogAuditTests.swift
//  SophonCoreTests
//
//  Unit tests for the catalog audit: a consistent fake catalog passes, each
//  violation class is reported for a deliberately broken one, dates are read
//  against the catalog's verification day, and staleness follows the date it
//  is given, for a deprecated preset still served as for a current one.
//

import Foundation
import SophonCore
import Testing

private enum CleanModel: LLMModelPreset {
    case old
    case new
    case newer
    case custom(String)

    static let allStandardCases: [Self] = [.old, .new, .newer]
    static let recommendedDefault: Self = .newer
    static let recommendedFallback: Self = .new
    static let freeAccess: LLMProviderFreeAccess = .permanentTier(note: "test")
    static let verifiedOn = LLMModelInfo.day(2026, 9, 23)

    var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }

    var info: LLMModelInfo {
        switch self {
        case .old: LLMModelInfo(modelID: "old", displayName: "Old", storageKey: "old", lifecycle: .retired(LLMModelInfo.day(2026, 8, 1)), tier: .free)
        case .new: LLMModelInfo(modelID: "new", displayName: "New", storageKey: "new", tier: .free, releaseDate: LLMModelInfo.day(2026, 9, 23))
        case .newer: LLMModelInfo(modelID: "newer", displayName: "Newer", storageKey: "newer", tier: .free)
        case let .custom(id): LLMModelInfo.custom(id)
        }
    }

    var successor: Self? {
        self == .old ? .new : nil
    }
}

private enum BrokenModel: LLMModelPreset {
    case one
    case two
    case twin
    case orphan
    case loopA
    case loopB
    case drifting
    case pointsAway
    case unlisted
    case mislabeled
    case formerly
    case misnumbered
    case custom(String)

    static let allStandardCases: [Self] = [
        .one, .two, .twin, .orphan, .loopA, .loopB, .drifting, .pointsAway, .mislabeled, .formerly, .misnumbered, .custom("rogue"),
    ]
    static let recommendedDefault: Self = .orphan
    static let recommendedFallback: Self = .orphan
    static let freeAccess: LLMProviderFreeAccess = .none
    static let verifiedOn = LLMModelInfo.day(2026, 9, 23)

    var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }

    var info: LLMModelInfo {
        switch self {
        case .one: LLMModelInfo(modelID: "one", displayName: "One", storageKey: "dup", tier: .free)
        case .two: LLMModelInfo(modelID: "two", displayName: "Two", storageKey: "dup")
        case .twin: LLMModelInfo(modelID: "one", displayName: "Twin", storageKey: "twin")
        case .orphan: LLMModelInfo(modelID: "orphan", displayName: "Orphan", storageKey: "orphan", lifecycle: .deprecated(shutdown: nil))
        case .loopA: LLMModelInfo(modelID: "loop-a", displayName: "A", storageKey: "loopA", lifecycle: .retired(nil))
        case .loopB: LLMModelInfo(modelID: "loop-b", displayName: "B", storageKey: "loopB", lifecycle: .retired(nil))
        case .drifting: LLMModelInfo(modelID: "drifting", displayName: "Drifting", storageKey: "drifting")
        case .pointsAway: LLMModelInfo(modelID: "points-away", displayName: "Points Away", storageKey: "pointsAway", lifecycle: .retired(nil))
        case .unlisted: LLMModelInfo(modelID: "unlisted", displayName: "Unlisted", storageKey: "unlisted")
        case .mislabeled: LLMModelInfo(modelID: "mislabeled", displayName: "Mislabeled (free)", storageKey: "mislabeled")
        case .formerly: LLMModelInfo(modelID: "formerly", displayName: "Formerly (Retired)", storageKey: "formerly")
        case .misnumbered:
            LLMModelInfo(
                modelID: "misnumbered", displayName: "Misnumbered", storageKey: "misnumbered",
                generation: .nan, pricing: LLMModelPricing(input: -1, output: .infinity), contextWindow: 0
            )
        case let .custom(id): LLMModelInfo.custom(id)
        }
    }

    var successor: Self? {
        switch self {
        case .loopA: .loopB
        case .loopB: .loopA
        case .drifting: .orphan
        case .pointsAway: .unlisted
        default: nil
        }
    }
}

/// Dates that do not fit a catalog verified on 2026-09-23, and a free tier
/// whose recommended default is paid.
private enum DatedModel: LLMModelPreset {
    case fromTheFuture
    case overdue
    case retiredAhead
    case closing
    case sunsetting
    case free
    case paid
    case custom(String)

    static let allStandardCases: [Self] = [.fromTheFuture, .overdue, .retiredAhead, .closing, .sunsetting, .free, .paid]
    static let recommendedDefault: Self = .paid
    static let recommendedFallback: Self = .free
    static let freeAccess: LLMProviderFreeAccess = .permanentTier(note: "test")
    static let verifiedOn = LLMModelInfo.day(2026, 9, 23)

    var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }

    var info: LLMModelInfo {
        switch self {
        case .fromTheFuture:
            LLMModelInfo(modelID: "future", displayName: "Future", storageKey: "future", releaseDate: LLMModelInfo.day(2026, 10, 1))
        case .overdue:
            LLMModelInfo(modelID: "overdue", displayName: "Overdue", storageKey: "overdue", lifecycle: .deprecated(shutdown: LLMModelInfo.day(2026, 9, 1)))
        case .retiredAhead:
            LLMModelInfo(modelID: "ahead", displayName: "Ahead", storageKey: "ahead", lifecycle: .retired(LLMModelInfo.day(2026, 12, 1)))
        case .closing:
            LLMModelInfo(modelID: "closing", displayName: "Closing", storageKey: "closing", lifecycle: .deprecated(shutdown: LLMModelInfo.day(2026, 10, 10)), tier: .free)
        case .sunsetting:
            LLMModelInfo(
                modelID: "sunsetting", displayName: "Sunsetting", storageKey: "sunsetting",
                lifecycle: .deprecated(shutdown: LLMModelInfo.day(2027, 3, 1)),
                pricing: LLMModelPricing(input: 1, output: 2, validThrough: LLMModelInfo.day(2027, 1, 20))
            )
        case .free:
            LLMModelInfo(modelID: "free", displayName: "Free", storageKey: "free", tier: .free)
        case .paid:
            LLMModelInfo(modelID: "paid", displayName: "Paid", storageKey: "paid")
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    var successor: Self? {
        switch self {
        case .overdue, .retiredAhead, .sunsetting: .free
        case .closing: .paid
        default: nil
        }
    }
}

/// A permanent free tier with no current preset on it, and a recommended
/// fallback the catalog does not list.
private enum StrayModel: LLMModelPreset {
    case listed
    case unlisted
    case custom(String)

    static let allStandardCases: [Self] = [.listed]
    static let recommendedDefault: Self = .listed
    static let recommendedFallback: Self = .unlisted
    static let freeAccess: LLMProviderFreeAccess = .permanentTier(note: "test")
    static let verifiedOn = LLMModelInfo.day(2026, 9, 23)

    var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }

    var info: LLMModelInfo {
        switch self {
        case .listed: LLMModelInfo(modelID: "listed", displayName: "Listed", storageKey: "listed")
        case .unlisted: LLMModelInfo(modelID: "unlisted", displayName: "Unlisted", storageKey: "unlisted")
        case let .custom(id): LLMModelInfo.custom(id)
        }
    }
}

struct LLMCatalogAuditTests {
    @Test
    func `A consistent catalog has no violations`() {
        #expect(LLMCatalogAudit.violations(in: CleanModel.self).isEmpty)
        #expect(LLMCatalogAudit.freeToPaidSuccessors(in: CleanModel.self).isEmpty)
    }

    @Test
    func `Each violation class is reported`() {
        let violations = LLMCatalogAudit.violations(in: BrokenModel.self)

        #expect(violations.contains { $0.contains("duplicate storage key") })
        #expect(violations.contains { $0.contains("does not round-trip") })
        #expect(violations.contains { $0.contains("orphan") && $0.contains("needs a successor chain") })
        #expect(violations.contains { $0.contains("cycles") })
        #expect(violations.contains { $0.contains("recommendedDefault") && $0.contains("not current") })
        #expect(violations.contains { $0.contains("must differ") })
        #expect(violations.contains { $0.hasPrefix("drifting") && $0.contains("which is not current") })
        #expect(violations.contains { $0.hasPrefix("one") && $0.contains("no permanent free tier") })
        #expect(violations.contains("one: duplicate model ID"))
        #expect(violations.contains("points-away: successor unlisted is not a catalog preset"))
        #expect(violations.contains("rogue: custom values do not belong in allStandardCases"))
    }

    @Test
    func `Display names and numbers that misstate the metadata are reported`() {
        let violations = LLMCatalogAudit.violations(in: BrokenModel.self)

        #expect(violations.contains { $0.hasPrefix("mislabeled:") && $0.contains("carries (free)") })
        #expect(violations.contains { $0.hasPrefix("formerly:") && $0.contains("carries (retired)") }, "the suffix is matched whatever its case")
        #expect(violations.contains("misnumbered: input price -1.0 is not a finite, non-negative number"))
        #expect(violations.contains("misnumbered: output price inf is not a finite, non-negative number"))
        #expect(violations.contains("misnumbered: context window 0 is not positive"))
        #expect(violations.contains("misnumbered: generation nan is not a finite number"))
        #expect(!violations.contains { $0.hasPrefix("two:") && $0.contains("display name") })
    }

    @Test
    func `A recommended preset must be listed, and a permanent free tier needs a current free preset`() {
        let violations = LLMCatalogAudit.violations(in: StrayModel.self)

        #expect(violations.contains("recommendedFallback unlisted is not in allStandardCases"))
        #expect(violations.contains("recommendedDefault listed must be on the provider's permanent free tier"))
        #expect(violations.contains("the provider has a permanent free tier, but no current preset is on it"))
    }

    @Test
    func `Dates are read against the catalog's verification day`() {
        let violations = LLMCatalogAudit.violations(in: DatedModel.self)

        #expect(violations.contains { $0.hasPrefix("future") && $0.contains("release date 2026-10-01") })
        #expect(violations.contains { $0.hasPrefix("overdue") && $0.contains("mark it retired") })
        #expect(violations.contains { $0.hasPrefix("ahead") && $0.contains("mark it deprecated until then") })
        #expect(!violations.contains { $0.hasPrefix("closing") }, "a shutdown that is still ahead is no violation")
        #expect(violations.contains { $0.contains("recommendedDefault paid must be on the provider's permanent free tier") })
    }

    @Test
    func `The same catalog reads differently on another day`() {
        // Nothing here depends on the day the test runs: both dates are handed in.
        let later = LLMCatalogAudit.violations(in: DatedModel.self, asOf: LLMModelInfo.day(2026, 12, 2))
        #expect(!later.contains { $0.hasPrefix("future") })
        #expect(!later.contains { $0.hasPrefix("ahead") })
        #expect(later.contains { $0.hasPrefix("closing") && $0.contains("mark it retired") })

        // The shutdown day itself still counts as served.
        let onTheDay = LLMCatalogAudit.violations(in: DatedModel.self, asOf: LLMModelInfo.day(2026, 10, 10))
        #expect(!onTheDay.contains { $0.hasPrefix("closing") })
    }

    @Test
    func `A time of day does not stretch the verification day`() {
        // Three in the afternoon, UTC, the day before the release.
        let afternoon = LLMModelInfo.day(2026, 9, 30).addingTimeInterval(15 * 3600)
        let violations = LLMCatalogAudit.violations(in: DatedModel.self, asOf: afternoon)
        #expect(violations.contains { $0.hasPrefix("future") }, "a release on the next day is after the day, whatever the hour")

        let onTheDay = LLMCatalogAudit.violations(in: DatedModel.self, asOf: LLMModelInfo.day(2026, 10, 1).addingTimeInterval(15 * 3600))
        #expect(!onTheDay.contains { $0.hasPrefix("future") })
    }

    @Test
    func `Free-to-paid successor edges are listed for a catalog with a free tier`() {
        #expect(LLMCatalogAudit.freeToPaidSuccessors(in: DatedModel.self) == ["closing -> paid"])
        #expect(LLMCatalogAudit.freeToPaidSuccessors(in: BrokenModel.self).isEmpty, "no permanent free tier, nothing to protect")
    }

    @Test
    func `Staleness reports what needs an edit: a passed shutdown and an old verification`() {
        #expect(LLMCatalogAudit.staleness(in: CleanModel.self, asOf: LLMModelInfo.day(2026, 9, 28)) == [])

        let soon = LLMCatalogAudit.staleness(in: DatedModel.self, asOf: LLMModelInfo.day(2026, 9, 28))
        #expect(soon == ["overdue: shut down on 2026-09-01, still marked deprecated; mark it retired"])

        let later = LLMCatalogAudit.staleness(in: DatedModel.self, asOf: LLMModelInfo.day(2026, 10, 12), maxVerificationAgeDays: 365)
        #expect(later.contains("closing: shut down on 2026-10-10, still marked deprecated; mark it retired"))

        let stale = LLMCatalogAudit.staleness(in: CleanModel.self, asOf: LLMModelInfo.day(2026, 11, 1))
        #expect(stale == ["catalog verified on 2026-09-23, 39 days ago; verify it again"])
    }

    @Test
    func `A deprecated preset still served has its dated price checked like a current one`() {
        let upcoming = LLMCatalogAudit.upcomingChanges(in: DatedModel.self, asOf: LLMModelInfo.day(2026, 12, 1))
        #expect(upcoming.contains("sunsetting: its price holds through 2027-01-20"))

        let stale = LLMCatalogAudit.staleness(in: DatedModel.self, asOf: LLMModelInfo.day(2027, 1, 22), maxVerificationAgeDays: 365)
        #expect(stale.contains("sunsetting: its price held through 2027-01-20; record the new one"))

        // Once the shutdown passed, the shutdown is the finding, not the price.
        let gone = LLMCatalogAudit.staleness(in: DatedModel.self, asOf: LLMModelInfo.day(2027, 3, 5), maxVerificationAgeDays: 365)
        #expect(gone.contains("sunsetting: shut down on 2027-03-01, still marked deprecated; mark it retired"))
        #expect(!gone.contains { $0.hasPrefix("sunsetting: its price") })
    }

    @Test
    func `Upcoming changes list what the catalog already knows is coming`() {
        #expect(LLMCatalogAudit.upcomingChanges(in: CleanModel.self, asOf: LLMModelInfo.day(2026, 9, 28)) == [])
        #expect(LLMCatalogAudit.upcomingChanges(in: DatedModel.self, asOf: LLMModelInfo.day(2026, 9, 28)) == ["closing: shuts down on 2026-10-10"])
        #expect(LLMCatalogAudit.upcomingChanges(in: DatedModel.self, asOf: LLMModelInfo.day(2026, 9, 28), horizonDays: 5) == [], "twelve days out is past a five-day horizon")
        #expect(LLMCatalogAudit.upcomingChanges(in: DatedModel.self, asOf: LLMModelInfo.day(2026, 10, 12)) == [], "a shutdown that passed is staleness, not news")
    }
}
