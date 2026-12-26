import Darwin
import Foundation
import IOKit

struct SystemSample {
    var cpuPercent: Double?
    var gpuPercent: Double?
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    var ramTemperature: Double?
    var downloadBytesPerSecond: Double?
    var uploadBytesPerSecond: Double?
    var memoryUsedBytes: UInt64?
    var memoryTotalBytes: UInt64
}

final class SystemSampler {
    private var previousTicks: CPUTicks?
    private var previousNetwork: [String: NetworkCounters]?
    private var previousNetworkTime: TimeInterval?
    private var lastNetworkRate: NetworkRate?
    private let pageSize: UInt64
    private let thermal = ThermalReader()

    init() {
        var size: vm_size_t = 0
        let result = host_page_size(mach_host_self(), &size)
        if result == KERN_SUCCESS, size > 0 {
            pageSize = UInt64(size)
        } else {
            pageSize = UInt64(getpagesize())
        }
    }

    func sample() -> SystemSample {
        let temps = thermal.temperatures()
        let network = readNetworkRate()
        return SystemSample(
            cpuPercent: readCPUPercent(),
            gpuPercent: readGPUPercent(),
            cpuTemperature: temps.cpu,
            gpuTemperature: temps.gpu,
            ramTemperature: temps.ram,
            downloadBytesPerSecond: network?.download,
            uploadBytesPerSecond: network?.upload,
            memoryUsedBytes: readMemoryUsed(),
            memoryTotalBytes: ProcessInfo.processInfo.physicalMemory
        )
    }

    private func readCPUPercent() -> Double? {
        guard let current = readCPUTicks() else { return nil }
        guard let previous = previousTicks else {
            previousTicks = current
            return nil
        }
        previousTicks = current

        let user = delta(current.user, previous.user)
        let system = delta(current.system, previous.system)
        let idle = delta(current.idle, previous.idle)
        let nice = delta(current.nice, previous.nice)
        let total = user + system + idle + nice
        guard total > 0 else { return 0 }

        let busy = user + system + nice
        return min(max(Double(busy) / Double(total) * 100, 0), 100)
    }

    private func readCPUTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        let capacity = MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) { rebound in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let ticks = info.cpu_ticks
        return CPUTicks(
            user: ticks.0,
            system: ticks.1,
            idle: ticks.2,
            nice: ticks.3
        )
    }

    private func readGPUPercent() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var best: Double?
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let percent = gpuUtilization(of: service) {
                best = max(best ?? percent, percent)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return best
    }

    private func gpuUtilization(of service: io_registry_entry_t) -> Double? {
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = properties?.takeRetainedValue() as? [String: Any],
              let stats = props["PerformanceStatistics"] as? [String: Any],
              let number = stats["Device Utilization %"] as? NSNumber else {
            return nil
        }
        return min(max(number.doubleValue, 0), 100)
    }

    private func readMemoryUsed() -> UInt64? {
        var stats = vm_statistics64()
        let capacity = MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let pages = UInt64(stats.internal_page_count)
            + UInt64(stats.wire_count)
            + UInt64(stats.compressor_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        let occupied = pages > purgeable ? pages - purgeable : 0
        let total = ProcessInfo.processInfo.physicalMemory
        return min(occupied * pageSize, total)
    }

    private func readNetworkRate() -> NetworkRate? {
        guard let current = readNetworkCounters() else { return lastNetworkRate }
        let now = ProcessInfo.processInfo.systemUptime
        defer {
            previousNetwork = current
            previousNetworkTime = now
        }

        guard let previous = previousNetwork, let previousTime = previousNetworkTime else {
            return nil
        }

        let elapsed = now - previousTime
        if elapsed < 0.4 {
            return lastNetworkRate
        }
        guard elapsed > 0 else { return lastNetworkRate }

        var download: UInt64 = 0
        var upload: UInt64 = 0
        for (name, counters) in current {
            guard let old = previous[name] else { continue }
            if counters.received >= old.received {
                download += counters.received - old.received
            }
            if counters.sent >= old.sent {
                upload += counters.sent - old.sent
            }
        }

        let rate = NetworkRate(
            download: Double(download) / elapsed,
            upload: Double(upload) / elapsed
        )
        lastNetworkRate = rate
        return rate
    }

    private func readNetworkCounters() -> [String: NetworkCounters]? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0, length > 0 else {
            return nil
        }

        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, u_int(mib.count), &buffer, &length, nil, 0) == 0 else {
            return nil
        }

        var counters: [String: NetworkCounters] = [:]
        var offset = 0
        buffer.withUnsafeBytes { raw in
            while offset + MemoryLayout<if_msghdr2>.stride <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                let messageLength = Int(header.ifm_msglen)
                guard messageLength > 0, offset + messageLength <= length else { break }

                if Int32(header.ifm_type) == RTM_IFINFO2,
                   let name = interfaceName(in: raw, offset: offset, messageLength: messageLength),
                   isCountedInterface(name),
                   isActive(header.ifm_flags) {
                    counters[name] = NetworkCounters(
                        received: header.ifm_data.ifi_ibytes,
                        sent: header.ifm_data.ifi_obytes
                    )
                }
                offset += messageLength
            }
        }
        return counters
    }

    private func interfaceName(
        in raw: UnsafeRawBufferPointer,
        offset: Int,
        messageLength: Int
    ) -> String? {
        let addressOffset = offset + MemoryLayout<if_msghdr2>.stride
        guard addressOffset + 8 <= offset + messageLength else { return nil }
        let address = raw.loadUnaligned(fromByteOffset: addressOffset, as: sockaddr_dl.self)
        let nameLength = Int(address.sdl_nlen)
        let nameOffset = addressOffset + 8
        guard nameLength > 0, nameOffset + nameLength <= offset + messageLength else { return nil }
        return String(decoding: Array(raw[nameOffset..<(nameOffset + nameLength)]), as: UTF8.self)
    }

    private func isCountedInterface(_ name: String) -> Bool {
        guard name.hasPrefix("en"), name.count > 2 else { return false }
        return name.dropFirst(2).allSatisfy(\.isNumber)
    }

    private func isActive(_ flags: Int32) -> Bool {
        flags & IFF_UP != 0 && flags & IFF_RUNNING != 0 && flags & IFF_LOOPBACK == 0
    }

    private func delta(_ current: UInt32, _ previous: UInt32) -> UInt64 {
        UInt64(current &- previous)
    }
}

private struct CPUTicks {
    var user: UInt32
    var system: UInt32
    var idle: UInt32
    var nice: UInt32
}

private struct NetworkCounters {
    var received: UInt64
    var sent: UInt64
}

private struct NetworkRate {
    var download: Double
    var upload: Double
}
