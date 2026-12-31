//
//  NetworkMonitor.swift
//  TrafficMonitoringApp
//
//  Created by 陶锐 on 2025/8/2.
//

import Foundation
import Darwin

protocol NetworkMonitorDelegate: AnyObject {
    func networkSpeedDidUpdate(upload: Double, download: Double)
}

struct InterfaceID: Hashable {
    let index: UInt32
    let name: String
}

struct InterfaceCounters: Equatable {
    let upload: UInt64
    let download: UInt64
}

struct NetworkRate: Equatable {
    let upload: Double
    let download: Double
}

typealias NetworkSnapshot = [InterfaceID: InterfaceCounters]

/// Only compare successful snapshots of the same interface. A failed read
/// must not replace the last good sample or its timestamp.
struct NetworkRateSampler {
    private var previous: NetworkSnapshot?
    private var lastUpdate: TimeInterval?

    mutating func update(_ snapshot: NetworkSnapshot?, at time: TimeInterval) -> NetworkRate? {
        guard let snapshot else { return nil }
        guard let previous, let lastUpdate else {
            self.previous = snapshot
            self.lastUpdate = time
            return nil
        }

        let elapsed = time - lastUpdate
        guard elapsed > 0 else { return nil }

        var upload = 0.0
        var download = 0.0
        for (id, counters) in snapshot {
            // A new interface needs a baseline; a removed one contributes no delta.
            guard let old = previous[id] else { continue }

            // A decreasing 64-bit counter indicates a reset/discontinuity.
            // Rebaseline that direction rather than interpreting it as traffic.
            if counters.upload >= old.upload {
                upload += Double(counters.upload - old.upload)
            }
            if counters.download >= old.download {
                download += Double(counters.download - old.download)
            }
        }

        self.previous = snapshot
        self.lastUpdate = time
        return NetworkRate(upload: upload / elapsed, download: download / elapsed)
    }
}

/// NET_RT_IFLIST2 supplies if_msghdr2/if_data64 instead of the
/// 32-bit if_data byte counters obtained via getifaddrs.
enum InterfaceStatsReader {
    static func read() -> NetworkSnapshot? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        let mibCount = u_int(mib.count)

        // Interfaces can be added between the sysctl size query and the data read.
        for _ in 0..<3 {
            var size = 0
            guard sysctl(&mib, mibCount, nil, &size, nil, 0) == 0, size > 0 else {
                return nil
            }

            var data = Data(count: size)
            var used = size
            let (result, error) = data.withUnsafeMutableBytes { buffer in
                let result = sysctl(&mib, mibCount, buffer.baseAddress, &used, nil, 0)
                return (result, errno)
            }
            if result != 0 {
                if error == ENOMEM { continue }
                return nil
            }

            guard used > 0, used <= size else { return nil }
            return parse(data, count: used)
        }
        return nil
    }

    private static func parse(_ data: Data, count: Int) -> NetworkSnapshot? {
        data.withUnsafeBytes { buffer in
            var offset = 0
            var snapshot: NetworkSnapshot = [:]

            while offset < count {
                // Routing messages share a 4-byte length/version/type prefix.
                guard count - offset >= 4 else { return nil }
                let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                let version = buffer.load(fromByteOffset: offset + 2, as: UInt8.self)
                let type = buffer.load(fromByteOffset: offset + 3, as: UInt8.self)
                guard length >= 4, length <= count - offset,
                      version == UInt8(RTM_VERSION) else { return nil }

                if type == UInt8(RTM_IFINFO2) {
                    guard length >= MemoryLayout<if_msghdr2>.size else { return nil }
                    let header = buffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    let index = UInt32(header.ifm_index)
                    var nameBuffer = [CChar](repeating: 0, count: Int(IFNAMSIZ))
                    let name: String? = nameBuffer.withUnsafeMutableBufferPointer { nameBuffer in
                        guard let base = nameBuffer.baseAddress,
                              if_indextoname(index, base) != nil else { return nil }
                        return String(cString: base)
                    }
                    // The interface list changed during the read. Reject this
                    // incomplete sample instead of silently replacing baselines.
                    guard let name else { return nil }

                    // Preserve the app's original exclusions.
                    if !name.hasPrefix("lo"), !name.hasPrefix("utun"), !name.hasPrefix("awdl") {
                        let id = InterfaceID(index: index, name: name)
                        snapshot[id] = InterfaceCounters(
                            upload: header.ifm_data.ifi_obytes,
                            download: header.ifm_data.ifi_ibytes
                        )
                    }
                }
                offset += length
            }
            return snapshot
        }
    }
}

class NetworkMonitor {
    weak var delegate: NetworkMonitorDelegate?
    private var timer: Timer?
    private var sampler = NetworkRateSampler()

    func startMonitoring() {
        guard timer == nil else { return }
        sampler = NetworkRateSampler()
        updateNetworkSpeed()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateNetworkSpeed()
        }
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        sampler = NetworkRateSampler()
    }

    deinit {
        timer?.invalidate()
    }

    private func updateNetworkSpeed() {
        let snapshot = InterfaceStatsReader.read()
        // Monotonic elapsed time is not affected by a manual clock change.
        let time = ProcessInfo.processInfo.systemUptime
        guard let rate = sampler.update(snapshot, at: time) else { return }
        delegate?.networkSpeedDidUpdate(upload: rate.upload, download: rate.download)
    }
}
