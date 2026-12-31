//
//  TrafficMonitoringAppTests.swift
//  TrafficMonitoringAppTests
//
//  Created by 陶锐 on 2025/8/1.
//

import Testing
@testable import TrafficMonitoringApp

struct TrafficMonitoringAppTests {
    private let wifi = InterfaceID(index: 1, name: "en0")
    private let ethernet = InterfaceID(index: 2, name: "en5")

    @Test func initialSampleOnlySetsBaseline() {
        var sampler = NetworkRateSampler()
        #expect(sampler.update([wifi: .init(upload: 10, download: 20)], at: 1) == nil)
        #expect(sampler.update([wifi: .init(upload: 30, download: 40)], at: 2)
                == NetworkRate(upload: 20, download: 20))
    }

    @Test func countersCross32BitBoundary() {
        var sampler = NetworkRateSampler()
        _ = sampler.update([wifi: .init(upload: 4_294_967_000, download: 4_294_967_100)], at: 1)
        #expect(sampler.update([wifi: .init(upload: 4_294_968_000, download: 4_294_968_100)], at: 2)
                == NetworkRate(upload: 1_000, download: 1_000))
    }

    @Test func newInterfaceDoesNotInjectHistoricalTraffic() {
        var sampler = NetworkRateSampler()
        _ = sampler.update([wifi: .init(upload: 100, download: 200)], at: 1)
        #expect(sampler.update([
            wifi: .init(upload: 110, download: 220),
            ethernet: .init(upload: 900_000, download: 1_000_000)
        ], at: 2) == NetworkRate(upload: 10, download: 20))
        #expect(sampler.update([
            wifi: .init(upload: 120, download: 240),
            ethernet: .init(upload: 900_030, download: 1_000_040)
        ], at: 3) == NetworkRate(upload: 40, download: 60))
    }

    @Test func removedInterfaceDoesNotHideRemainingTraffic() {
        var sampler = NetworkRateSampler()
        _ = sampler.update([
            wifi: .init(upload: 100, download: 200),
            ethernet: .init(upload: 900_000, download: 1_000_000)
        ], at: 1)
        #expect(sampler.update([wifi: .init(upload: 110, download: 220)], at: 2)
                == NetworkRate(upload: 10, download: 20))
    }

    @Test func failedSampleDoesNotResetCountersOrTime() {
        var sampler = NetworkRateSampler()
        _ = sampler.update([wifi: .init(upload: 1_000_000, download: 2_000_000)], at: 1)
        #expect(sampler.update(nil, at: 2) == nil)
        #expect(sampler.update([wifi: .init(upload: 1_000_200, download: 2_000_400)], at: 3)
                == NetworkRate(upload: 100, download: 200))
    }

    @Test func resetIsRebaselinedIndependentlyForEachDirection() {
        var sampler = NetworkRateSampler()
        _ = sampler.update([wifi: .init(upload: 1000, download: 2000)], at: 1)
        #expect(sampler.update([wifi: .init(upload: 5, download: 2020)], at: 2)
                == NetworkRate(upload: 0, download: 20))
        #expect(sampler.update([wifi: .init(upload: 15, download: 2040)], at: 3)
                == NetworkRate(upload: 10, download: 20))
    }

    @Test func interfaceWithReusedNameAndDifferentIndexStartsNewBaseline() {
        var sampler = NetworkRateSampler()
        _ = sampler.update([wifi: .init(upload: 100, download: 200)], at: 1)
        let replaced = InterfaceID(index: 9, name: wifi.name)
        #expect(sampler.update([replaced: .init(upload: 999_999, download: 999_999)], at: 2)
                == NetworkRate(upload: 0, download: 0))
    }

    @Test func nonPositiveTimeDoesNotReplaceBaseline() {
        var sampler = NetworkRateSampler()
        _ = sampler.update([wifi: .init(upload: 100, download: 200)], at: 1)
        #expect(sampler.update([wifi: .init(upload: 500, download: 500)], at: 1) == nil)
        #expect(sampler.update([wifi: .init(upload: 110, download: 220)], at: 2)
                == NetworkRate(upload: 10, download: 20))
    }
}
