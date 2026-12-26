import Foundation
import IOKit

final class ThermalReader {
    private var connection: io_connect_t = 0
    private var cpuKeys: [String] = []
    private var gpuKeys: [String] = []
    private var ramKeys: [String] = []
    private let hid = HIDTemperatures()

    init() {
        openSMC()
        discoverKeys()
    }

    deinit {
        if connection != 0 {
            IOServiceClose(connection)
        }
    }

    func temperatures() -> (cpu: Double?, gpu: Double?, ram: Double?) {
        let cpu = average(of: cpuKeys) ?? hid.cpuTemperature()
        let gpu = average(of: gpuKeys) ?? hid.gpuTemperature()
        let ram = average(of: ramKeys)
        return (cpu, gpu, ram)
    }

    private func openSMC() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        var port: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &port) == KERN_SUCCESS else { return }
        connection = port
    }

    private func discoverKeys() {
        guard connection != 0, let count = keyCount(), count > 0 else { return }
        var cpu: [String] = []
        var gpu: [String] = []
        var ramProximity: [String] = []
        var ramChannels: [String] = []
        var ramFallback: [String] = []
        var intelCPU: [String] = []
        var intelGPU: [String] = []

        for index in 0..<count {
            guard let key = key(at: index) else { continue }
            if key.hasPrefix("Tp") || key.hasPrefix("Te") {
                cpu.append(key)
            } else if key.hasPrefix("Tg") {
                gpu.append(key)
            } else if key.count == 4, key.hasPrefix("Tm"), key.hasSuffix("p") {
                ramProximity.append(key)
            } else if key.hasPrefix("TRD"), key != "TRDX" {
                ramChannels.append(key)
            } else if key == "TMVR" || key == "TM0P" || key == "TM1P" {
                ramFallback.append(key)
            } else if key == "TC0P" || key == "TC0D" || key == "TC0E" || key == "TC0F" {
                intelCPU.append(key)
            } else if key == "TG0P" || key == "TG0D" || key == "TG0H" {
                intelGPU.append(key)
            }
        }

        cpuKeys = cpu.isEmpty ? intelCPU : cpu
        gpuKeys = gpu.isEmpty ? intelGPU : gpu
        if !ramProximity.isEmpty {
            ramKeys = ramProximity
        } else if !ramChannels.isEmpty {
            ramKeys = ramChannels
        } else {
            ramKeys = ramFallback
        }
    }

    private func average(of keys: [String]) -> Double? {
        var sum = 0.0
        var count = 0
        for key in keys {
            guard let value = readTemperature(key) else { continue }
            sum += value
            count += 1
        }
        guard count > 0 else { return nil }
        return sum / Double(count)
    }

    private func keyCount() -> Int? {
        guard let bytes = readBytes("#KEY"), bytes.count >= 4 else { return nil }
        let value = Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
        guard value > 0, value < 10_000 else { return nil }
        return value
    }

    private func key(at index: Int) -> String? {
        var input = [UInt8](repeating: 0, count: 80)
        input[42] = 8
        input[44] = UInt8(index & 0xff)
        input[45] = UInt8((index >> 8) & 0xff)
        input[46] = UInt8((index >> 16) & 0xff)
        input[47] = UInt8((index >> 24) & 0xff)
        guard let output = call(input) else { return nil }
        return String(bytes: output[0..<4].reversed(), encoding: .ascii)
    }

    private func readTemperature(_ key: String) -> Double? {
        guard let bytes = readBytes(key), bytes.count >= 4 else { return nil }
        let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
        let value = Double(Float(bitPattern: bits))
        guard value.isFinite, value > 10, value < 120 else { return nil }
        return value
    }

    private func readBytes(_ key: String) -> [UInt8]? {
        var info = [UInt8](repeating: 0, count: 80)
        info.replaceSubrange(0..<4, with: Array(key.utf8.reversed()))
        info[42] = 9
        guard let meta = call(info) else { return nil }
        let size = meta[28]
        guard size > 0, size <= 32 else { return nil }
        let type = String(bytes: meta[32..<36].reversed(), encoding: .ascii) ?? ""
        guard type == "flt " || type == "ui32" else { return nil }

        var request = [UInt8](repeating: 0, count: 80)
        request.replaceSubrange(0..<4, with: Array(key.utf8.reversed()))
        request[28] = size
        request[42] = 5
        guard let packet = call(request) else { return nil }
        return Array(packet[48..<(48 + Int(size))])
    }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        guard connection != 0 else { return nil }
        var output = [UInt8](repeating: 0, count: 80)
        var size = 80
        let code = input.withUnsafeBytes { rawInput in
            output.withUnsafeMutableBytes { rawOutput in
                IOConnectCallStructMethod(
                    connection,
                    2,
                    rawInput.baseAddress,
                    80,
                    rawOutput.baseAddress,
                    &size
                )
            }
        }
        guard code == kIOReturnSuccess, size == 80, output[40] == 0 else { return nil }
        return output
    }
}

private final class HIDTemperatures {
    private typealias CreateClient = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias SetMatching = @convention(c) (AnyObject?, CFDictionary?) -> Int32
    private typealias CopyServices = @convention(c) (AnyObject?) -> Unmanaged<AnyObject>?
    private typealias CopyProperty = @convention(c) (AnyObject?, CFString) -> Unmanaged<AnyObject>?
    private typealias CopyEvent = @convention(c) (AnyObject?, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias FloatValue = @convention(c) (AnyObject?, Int32) -> Double

    private let client: AnyObject?
    private let services: [AnyObject]
    private let names: [String]
    private let copyEvent: CopyEvent?
    private let floatValue: FloatValue?
    private let temperatureField = Int32(15 << 16)

    init() {
        let path = "/System/Library/Frameworks/IOKit.framework/IOKit"
        guard let handle = dlopen(path, RTLD_NOW),
              let createSymbol = dlsym(handle, "IOHIDEventSystemClientCreate"),
              let matchSymbol = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
              let servicesSymbol = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
              let propertySymbol = dlsym(handle, "IOHIDServiceClientCopyProperty"),
              let eventSymbol = dlsym(handle, "IOHIDServiceClientCopyEvent"),
              let floatSymbol = dlsym(handle, "IOHIDEventGetFloatValue") else {
            client = nil
            services = []
            names = []
            copyEvent = nil
            floatValue = nil
            return
        }

        let create = unsafeBitCast(createSymbol, to: CreateClient.self)
        let setMatching = unsafeBitCast(matchSymbol, to: SetMatching.self)
        let copyServices = unsafeBitCast(servicesSymbol, to: CopyServices.self)
        let copyProperty = unsafeBitCast(propertySymbol, to: CopyProperty.self)
        copyEvent = unsafeBitCast(eventSymbol, to: CopyEvent.self)
        floatValue = unsafeBitCast(floatSymbol, to: FloatValue.self)

        guard let clientRef = create(kCFAllocatorDefault) else {
            client = nil
            services = []
            names = []
            return
        }
        let created = clientRef.takeRetainedValue()
        let matching: [String: Int] = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 0x05]
        _ = setMatching(created, matching as CFDictionary)
        let copied = copyServices(created)?.takeRetainedValue() as? [AnyObject] ?? []
        client = created
        services = copied
        names = copied.map { service in
            guard let value = copyProperty(service, "Product" as CFString)?.takeRetainedValue() as? String else {
                return ""
            }
            return value
        }
    }

    func cpuTemperature() -> Double? {
        average(where: { name in
            let lower = name.lowercased()
            return lower.contains("tdie") || lower.contains("pacc mtr") || lower.contains("eacc mtr")
        })
    }

    func gpuTemperature() -> Double? {
        average(where: { $0.lowercased().contains("gpu") })
    }

    private func average(where matches: (String) -> Bool) -> Double? {
        guard let copyEvent, let floatValue else { return nil }
        var sum = 0.0
        var count = 0
        for (index, name) in names.enumerated() where matches(name) {
            guard let event = copyEvent(services[index], 15, 0, 0)?.takeRetainedValue() else { continue }
            let value = floatValue(event, temperatureField)
            guard value.isFinite, value > 10, value < 120 else { continue }
            sum += value
            count += 1
        }
        guard count > 0 else { return nil }
        return sum / Double(count)
    }
}
