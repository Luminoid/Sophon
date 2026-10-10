//
//  LLMModelInfoTests.swift
//  SophonCoreTests
//
//  Catalog metadata: day construction, lifecycle dates, and the open
//  currency type.
//

import Foundation
import SophonCore
import Testing

struct LLMModelInfoTests {
    @Test
    func `Catalog days are midnight UTC`() {
        let date = LLMModelInfo.day(2026, 9, 13)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let components = calendar.dateComponents([.year, .month, .day, .hour], from: date)
        #expect(components.year == 2026 && components.month == 9 && components.day == 13 && components.hour == 0)
    }

    @Test
    func `A deprecated model is served through the end of its shutdown day`() {
        let shutdown = LLMModelInfo.day(2026, 10, 10)
        let lifecycle = LLMModelLifecycle.deprecated(shutdown: shutdown)
        #expect(lifecycle.shutdownDate == shutdown)
        #expect(lifecycle.isServed(asOf: LLMModelInfo.day(2026, 10, 9)))
        #expect(lifecycle.isServed(asOf: shutdown.addingTimeInterval(23 * 3600)))
        #expect(!lifecycle.isServed(asOf: LLMModelInfo.day(2026, 10, 11)))
        #expect(!lifecycle.isCurrent)
    }

    @Test
    func `Lifecycles without a date fall back on their kind`() {
        let anyDay = LLMModelInfo.day(2030, 1, 1)
        #expect(LLMModelLifecycle.current.isServed(asOf: anyDay))
        #expect(LLMModelLifecycle.current.shutdownDate == nil)
        #expect(LLMModelLifecycle.deprecated(shutdown: nil).isServed(asOf: anyDay))
        #expect(!LLMModelLifecycle.retired(nil).isServed(asOf: anyDay))
        #expect(!LLMModelLifecycle.retired(anyDay).isServed(asOf: LLMModelInfo.day(2020, 1, 1)))
        #expect(LLMModelLifecycle.retired(anyDay).shutdownDate == anyDay)
    }

    @Test
    func `Currencies are an open set with two named values`() {
        #expect(LLMCurrency.usd.rawValue == "USD")
        #expect(LLMCurrency.cny.rawValue == "CNY")
        #expect(LLMCurrency(rawValue: "EUR") != .usd)
        #expect(LLMCurrency(rawValue: "USD") == .usd)
        #expect(LLMModelPricing(input: 1, output: 2).currency == .usd)
        #expect(LLMModelPricing(input: 1, output: 2, currency: .cny) != LLMModelPricing(input: 1, output: 2))
    }

    @Test
    func `A custom ID is treated as current, paid, and without sampling parameters`() {
        let info = LLMModelInfo.custom("my-model")
        #expect(info.modelID == "my-model")
        #expect(info.displayName == "my-model")
        #expect(info.storageKey == "custom")
        #expect(info.lifecycle.isCurrent)
        #expect(info.tier == .paid)
        #expect(info.supportsImageInput)
        #expect(!info.supportsTemperature)
    }
}
