//
//  LLMModelStoreTests.swift
//  SophonCoreTests
//
//  Unit tests for the generic model store and the adoption helpers every
//  catalog inherits from `LLMModelPreset`, against a fake catalog.
//

import Foundation
import SophonCore
import SophonTestSupport
import Testing

private enum FakeModel: LLMModelPreset {
    case alpha
    case beta
    case gamma
    case legacy
    case loopA
    case loopB
    case custom(String)

    static let allStandardCases: [Self] = [.alpha, .beta, .gamma, .legacy, .loopA, .loopB]
    static let recommendedDefault: Self = .beta
    static let recommendedFallback: Self = .alpha
    static let freeAccess: LLMProviderFreeAccess = .permanentTier(note: "test")
    static let verifiedOn = LLMModelInfo.day(2026, 9, 23)

    var customModelID: String? {
        if case let .custom(id) = self { return id }
        return nil
    }

    var info: LLMModelInfo {
        switch self {
        case .alpha:
            LLMModelInfo(modelID: "fake-alpha", displayName: "Alpha", storageKey: "alpha", tier: .free, generation: 1)
        case .beta:
            LLMModelInfo(modelID: "fake-beta", displayName: "Beta", storageKey: "beta", generation: 2)
        case .gamma:
            LLMModelInfo(modelID: "fake-gamma", displayName: "Gamma", storageKey: "gamma", generation: 3, supportsImageInput: false)
        case .legacy:
            LLMModelInfo(modelID: "fake-legacy", displayName: "Legacy", storageKey: "legacy", lifecycle: .deprecated(shutdown: nil), generation: 0.5)
        case .loopA:
            LLMModelInfo(modelID: "fake-loop-a", displayName: "Loop A", storageKey: "loopA", lifecycle: .retired(nil))
        case .loopB:
            LLMModelInfo(modelID: "fake-loop-b", displayName: "Loop B", storageKey: "loopB", lifecycle: .retired(nil))
        case let .custom(id):
            LLMModelInfo.custom(id)
        }
    }

    var successor: Self? {
        switch self {
        case .legacy: .alpha
        case .loopA: .loopB
        case .loopB: .loopA
        default: nil
        }
    }
}

struct LLMModelStoreTests {
    private static func makeDefaults() -> UserDefaults {
        LLMTestSupport.makeDefaults()
    }

    private static func makeStore(
        defaults: UserDefaults,
        fallbackModel: FakeModel = .alpha,
        availableModels: [FakeModel] = [.alpha, .beta, .gamma]
    ) -> LLMModelStore<FakeModel> {
        LLMModelStore(
            defaults: defaults,
            modelDefaultsKey: "test.model",
            customModelDefaultsKey: "test.customModel",
            defaultModel: .beta,
            fallbackModel: fallbackModel,
            availableModels: availableModels
        )
    }

    // MARK: - Resolution

    @Test
    func `Returns the default when nothing is stored`() {
        #expect(Self.makeStore(defaults: Self.makeDefaults()).current == .beta)
    }

    @Test
    func `Keeps a stored model that is in the catalog`() {
        let defaults = Self.makeDefaults()
        defaults.set("gamma", forKey: "test.model")
        #expect(Self.makeStore(defaults: defaults).current == .gamma)
    }

    @Test
    func `Walks a pruned model to its successor`() {
        let defaults = Self.makeDefaults()
        defaults.set("legacy", forKey: "test.model")
        #expect(Self.makeStore(defaults: defaults).current == .alpha)
    }

    @Test
    func `A successor cycle resolves to the fallback instead of hanging`() {
        let defaults = Self.makeDefaults()
        defaults.set("loopA", forKey: "test.model")
        #expect(Self.makeStore(defaults: defaults).current == .alpha)
    }

    @Test
    func `Unknown storage keys and blank custom IDs fall back`() {
        let unknown = Self.makeDefaults()
        unknown.set("nope", forKey: "test.model")
        #expect(Self.makeStore(defaults: unknown).current == .alpha)

        let blank = Self.makeDefaults()
        blank.set("custom", forKey: "test.model")
        blank.set("  ", forKey: "test.customModel")
        #expect(Self.makeStore(defaults: blank).current == .alpha)
    }

    @Test
    func `Custom models pass through regardless of catalog`() {
        let defaults = Self.makeDefaults()
        defaults.set("custom", forKey: "test.model")
        defaults.set("my-model", forKey: "test.customModel")
        #expect(Self.makeStore(defaults: defaults).current == .custom("my-model"))
    }

    @Test
    func `A custom ID naming an offered preset resolves to that preset`() {
        let defaults = Self.makeDefaults()
        let store = Self.makeStore(defaults: defaults)

        store.select(.custom(" fake-gamma\n"))
        #expect(defaults.string(forKey: "test.model") == "gamma")
        #expect(store.current == .gamma)

        // A custom ID stored before this rule is read back as the preset too.
        defaults.set("custom", forKey: "test.model")
        defaults.set("fake-beta", forKey: "test.customModel")
        #expect(store.current == .beta)

        // Outside the roster the typed ID stays custom: no successor walk undoes it.
        store.select(.custom("fake-legacy"))
        #expect(defaults.string(forKey: "test.model") == "custom")
        #expect(store.current == .custom("fake-legacy"))
    }

    @Test
    func `current never returns a preset outside the app's roster`() {
        // Fallback outside the roster: an unknown key resolves to the app's default, which is offered.
        let unknown = Self.makeDefaults()
        unknown.set("nope", forKey: "test.model")
        #expect(Self.makeStore(defaults: unknown, fallbackModel: .alpha, availableModels: [.beta, .gamma]).current == .beta)

        // Default outside the roster: a fresh install gets an offered preset.
        #expect(Self.makeStore(defaults: Self.makeDefaults(), availableModels: [.gamma]).current == .gamma)

        // A pruned model whose chain ends outside the roster lands on an offered preset too.
        let pruned = Self.makeDefaults()
        pruned.set("legacy", forKey: "test.model")
        #expect(Self.makeStore(defaults: pruned, fallbackModel: .alpha, availableModels: [.gamma]).current == .gamma)

        // An empty roster cannot substitute anything and hands back the fallback itself.
        #expect(Self.makeStore(defaults: unknown, fallbackModel: .alpha, availableModels: []).current == .alpha)
        #expect(Self.makeStore(defaults: Self.makeDefaults(), availableModels: []).current == .beta)
    }

    @Test
    func `A stand-in prefers the free tier over the first preset in the roster`() {
        // Rosters list the flagship first; a silent substitution must not land on it.
        let store = Self.makeStore(defaults: Self.makeDefaults(), availableModels: [.gamma, .alpha])
        #expect(store.current == .alpha)

        // A deprecated preset never stands in while a served one is offered.
        let withLegacy = Self.makeStore(defaults: Self.makeDefaults(), availableModels: [.legacy, .gamma])
        #expect(withLegacy.current == .gamma)
    }

    // MARK: - Fallback

    @Test
    func `The resolved fallback is the configured one when the app offers it`() {
        let defaults = Self.makeDefaults()
        defaults.set("gamma", forKey: "test.model")
        let store = Self.makeStore(defaults: defaults)
        #expect(store.resolvedFallback == .alpha)

        let custom = Self.makeStore(defaults: defaults, fallbackModel: .custom("safe-model"), availableModels: [.gamma])
        #expect(custom.resolvedFallback == .custom("safe-model"), "a custom ID always counts as offered")
    }

    @Test
    func `A selection that is the fallback itself falls back to another preset`() {
        // The user picked the configured fallback, and it is the model that just failed.
        let defaults = Self.makeDefaults()
        defaults.set("alpha", forKey: "test.model")
        let store = Self.makeStore(defaults: defaults)
        #expect(store.current == .alpha)
        #expect(store.resolvedFallback == .beta, "the app's default, not the model that failed")

        store.resetToFallback()
        #expect(store.current == .beta)
        #expect(store.resolvedFallback == .alpha, "from the default, the configured fallback is next")

        // With nothing else offered there is nothing to switch to.
        let alone = Self.makeStore(defaults: defaults, availableModels: [.beta])
        #expect(alone.current == .beta)
        #expect(alone.resolvedFallback == .beta)
    }

    @Test
    func `A fallback outside the roster resolves to an offered preset other than the failing one`() {
        // The selection (the app's default, beta) is the model that just failed.
        let store = Self.makeStore(defaults: Self.makeDefaults(), fallbackModel: .alpha, availableModels: [.beta, .gamma])
        #expect(store.current == .beta)
        #expect(store.resolvedFallback == .gamma)

        // With another selection failing, the app's default is the first choice.
        let defaults = Self.makeDefaults()
        defaults.set("gamma", forKey: "test.model")
        let other = Self.makeStore(defaults: defaults, fallbackModel: .alpha, availableModels: [.beta, .gamma])
        #expect(other.resolvedFallback == .beta)
    }

    @Test
    func `resetToFallback persists an offered preset when the fallback is outside the roster`() {
        let defaults = Self.makeDefaults()
        defaults.set("gamma", forKey: "test.model")
        let store = Self.makeStore(defaults: defaults, fallbackModel: .legacy, availableModels: [.gamma, .alpha])

        store.resetToFallback()
        #expect(defaults.string(forKey: "test.model") == "alpha")
        #expect(store.current == .alpha)
    }

    // MARK: - Retirement

    @Test
    func `A retired selection resets to the fallback and is remembered`() {
        let store = Self.makeStore(defaults: Self.makeDefaults())
        var retired: Set<String> = []

        #expect(store.recordRetirement(of: "fake-beta", retired: &retired) == .reset(to: .alpha))
        #expect(store.current == .alpha)
        #expect(retired == ["fake-beta"])
    }

    @Test
    func `When the default and the fallback are both retired the selection does not swap back`() {
        // Default beta fails, the selection moves to alpha, then alpha fails too.
        let store = Self.makeStore(defaults: Self.makeDefaults())
        var retired: Set<String> = []
        _ = store.recordRetirement(of: "fake-beta", retired: &retired)

        #expect(store.recordRetirement(of: "fake-alpha", retired: &retired) == .reset(to: .gamma), "not back to beta, which failed a moment ago")
        #expect(store.current == .gamma)

        // With nothing left, the selection stays where it is.
        #expect(store.recordRetirement(of: "fake-gamma", retired: &retired) == .reset(to: .gamma))
        #expect(store.current == .gamma)
        #expect(store.resolvedFallback(avoiding: retired) == .gamma)
    }

    @Test
    func `A 404 for a model an earlier call already moved off is not a pinned model`() {
        let store = Self.makeStore(defaults: Self.makeDefaults())
        var retired: Set<String> = []
        _ = store.recordRetirement(of: "fake-beta", retired: &retired)

        // A second call built its request for beta before the reset landed.
        #expect(store.recordRetirement(of: "fake-beta", retired: &retired) == .alreadyReset)
        #expect(store.current == .alpha, "the selection is not moved a second time")
    }

    @Test
    func `A 404 for a model the selection never named leaves it alone`() {
        let store = Self.makeStore(defaults: Self.makeDefaults())
        var retired: Set<String> = []

        #expect(store.recordRetirement(of: "pinned-model", retired: &retired) == .pinned)
        #expect(store.current == .beta)
        #expect(retired.isEmpty)
    }

    @Test
    func `Applying a retirement writes the one warning each outcome calls for`() {
        let store = Self.makeStore(defaults: Self.makeDefaults(), availableModels: [.beta, .alpha])
        var retired: Set<String> = []
        let recorder = LLMLogRecorder()
        func apply(_ failing: String) -> LLMModelStore<FakeModel>.RetirementOutcome {
            recorder.record {
                store.applyRetirement(of: failing, retired: &retired, providerName: "Fake", verdict: "returned 404 (retired)", category: .core)
            }
        }

        #expect(apply("pinned-model") == .pinned)
        #expect(apply("fake-beta") == .reset(to: .alpha))
        #expect(apply("fake-beta") == .alreadyReset)
        #expect(apply("fake-alpha") == .reset(to: .alpha), "nothing else is offered")
        #expect(recorder.messages(at: .warning) == [
            "Fake model 'custom' returned 404 (retired); the stored selection 'fake-beta' is kept",
            "Fake model 'fake-beta' returned 404 (retired); reset selection to fake-alpha",
            "Fake model 'fake-beta' returned 404 (retired); an earlier call already moved the selection to fake-alpha",
            "Fake model 'fake-alpha' returned 404 (retired); no other model is offered, so the selection is kept",
        ])
    }

    // MARK: - Persistence

    @Test
    func `Select persists the storage key and custom ID`() {
        let defaults = Self.makeDefaults()
        let store = Self.makeStore(defaults: defaults)

        store.select(.gamma)
        #expect(defaults.string(forKey: "test.model") == "gamma")

        store.select(.custom("my-model"))
        #expect(defaults.string(forKey: "test.model") == "custom")
        #expect(defaults.string(forKey: "test.customModel") == "my-model")
    }

    @Test
    func `A pasted custom ID is stored and read back trimmed`() {
        let defaults = Self.makeDefaults()
        let store = Self.makeStore(defaults: defaults)

        store.select(.custom(" gpt-x\n"))
        #expect(defaults.string(forKey: "test.customModel") == "gpt-x")
        #expect(store.current == .custom("gpt-x"))

        // A value an earlier version stored untrimmed is trimmed on the way out.
        defaults.set("  my-model \n", forKey: "test.customModel")
        #expect(store.current.modelID == "my-model")
    }

    @Test
    func `resetToFallback persists a custom fallback's ID too`() {
        let defaults = Self.makeDefaults()
        defaults.set("gamma", forKey: "test.model")
        let store = Self.makeStore(defaults: defaults, fallbackModel: .custom("safe-model"))

        store.resetToFallback()
        #expect(defaults.string(forKey: "test.model") == "custom")
        #expect(defaults.string(forKey: "test.customModel") == "safe-model")
        #expect(store.current == .custom("safe-model"))
    }

    // MARK: - Preset helpers

    @Test
    func `current excludes deprecated and retired presets in catalog order`() {
        #expect(FakeModel.current == [.alpha, .beta, .gamma])
        #expect(FakeModel.legacy.isDeprecated)
        #expect(!FakeModel.alpha.isDeprecated)
    }

    @Test
    func `Tier, generation, and capability filters narrow current`() {
        #expect(FakeModel.currentFreeTier == [.alpha])
        #expect(FakeModel.current(minimumGeneration: 2) == [.beta, .gamma])
        #expect(FakeModel.currentWithImageInput == [.alpha, .beta])
    }

    @Test
    func `Storage keys round-trip and custom is reconstructed from its ID`() {
        for preset in FakeModel.allStandardCases {
            #expect(FakeModel.from(storageKey: preset.storageKey) == preset)
        }
        #expect(FakeModel.from(storageKey: "custom", customModelID: "x") == .custom("x"))
        #expect(FakeModel.from(storageKey: "custom") == nil)
        #expect(FakeModel.custom("x").isCustom)
        #expect(FakeModel.custom("x").displayName == "x")
    }

    // MARK: - Substitution Notice

    @Test
    func `A stored model that resolves to another logs one notice naming both IDs`() {
        let defaults = Self.makeDefaults()
        // A key of its own: `once` remembers a substitution for the life of the process.
        let key = "test.model.notice.\(UUID().uuidString)"
        let store = LLMModelStore<FakeModel>(
            defaults: defaults,
            modelDefaultsKey: key,
            customModelDefaultsKey: "test.customModel",
            defaultModel: .beta,
            fallbackModel: .alpha,
            availableModels: [.alpha, .beta, .gamma]
        )
        store.select(.legacy)
        let recorder = LLMLogRecorder()
        recorder.record {
            #expect(store.current == .alpha)
            #expect(store.current == .alpha)
        }
        let notices = recorder.entries(at: .notice)
        #expect(notices.count == 1, "logged once per pair, not on every read")
        #expect(notices.first?.category == "Models")
        #expect(notices.first?.message == "\(key): using fake-alpha in place of fake-legacy; the stored model is not offered (successor chain or stand-in)")
    }

    @Test
    func `A stored model the app offers resolves silently`() {
        let defaults = Self.makeDefaults()
        let store = Self.makeStore(defaults: defaults)
        store.select(.gamma)
        let recorder = LLMLogRecorder()
        recorder.record {
            #expect(store.current == .gamma)
        }
        #expect(recorder.entries.isEmpty)
    }

    @Test
    func `An unknown storage key falls back without quoting the value`() {
        let defaults = Self.makeDefaults()
        let key = "test.model.unknown.\(UUID().uuidString)"
        defaults.set("no-such-model", forKey: key)
        let store = LLMModelStore<FakeModel>(
            defaults: defaults,
            modelDefaultsKey: key,
            customModelDefaultsKey: "test.customModel",
            defaultModel: .beta,
            fallbackModel: .alpha,
            availableModels: [.alpha, .beta]
        )
        let recorder = LLMLogRecorder()
        recorder.record {
            #expect(store.current == .alpha)
        }
        #expect(recorder.messages(at: .notice) == ["\(key): using fake-alpha in place of an unknown storage key; the stored key names no known model (successor chain or stand-in)"])
    }
}

extension LLMModelStoreTests {
    @Test
    func `Feed additions are opt in and exclude all compiled IDs even hidden and retired ones`() throws {
        let json = #"{"schemaVersion":1,"revision":7,"providers":{"demo":["fake-alpha","fake-gamma","fake-legacy","fake-loop-a","new"],"demo.china":["local"]}}"#
        let snapshot = try LLMModelFeed.Snapshot(data: Data(json.utf8))
        let store = Self.makeStore(defaults: Self.makeDefaults(), availableModels: [.alpha, .beta])
        let options = snapshot.catalogAdditions(for: FakeModel.self, provider: "demo")
        #expect(options == [.custom("new")])
        #expect(snapshot.catalogAdditions(for: FakeModel.self, provider: "demo.china") == [.custom("local")])
        #expect(snapshot.catalogAdditions(for: FakeModel.self, provider: "missing").isEmpty)
        #expect(store.current == .beta)
        try store.select(#require(options.first))
        #expect(store.current == .custom("new"))
        #expect(!store.current.info.supportsTemperature)
        #expect(store.resolvedFallback == .alpha)
    }
}

extension LLMModelStoreTests {
    @Test(arguments: ["", " ", "sk-example", "gsk_example", "AIzaExample", "org/sk-example", "ghp_example", "token@example.test", "a/../b", "a//b", "bad\nid", String(repeating: "a", count: 257)])
    func `Unsafe pasted or previously saved IDs are never used`(id: String) {
        let defaults = Self.makeDefaults()
        let store = Self.makeStore(defaults: defaults)
        store.select(.custom("org/safe:free"))
        store.select(.custom(id))
        #expect(store.current == .custom("org/safe:free"))
        #expect(defaults.string(forKey: store.customModelDefaultsKey) == "org/safe:free")
        defaults.set(id, forKey: store.customModelDefaultsKey)
        #expect(store.current == .alpha)
    }

    @Test
    func `Model IDs support provider paths and fine-tuning IDs while unsafe provider labels are redacted`() {
        for id in ["tunedModels/model-v2", "org/model:free", "ft:gpt-4.1:team:name:abc", "glm-5.3-flash"] {
            #expect(LLMModelID.isSafeForSelection(id))
        }
        for value in ["user@example.test", "sk-example", "a\nb", "error message", "https://example.test/key?x=y"] {
            #expect(LLMDiagnostic.token(value) == "redacted")
        }
    }
}
