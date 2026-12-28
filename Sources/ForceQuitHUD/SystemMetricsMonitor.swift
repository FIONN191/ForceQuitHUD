import Darwin
import ForceQuitHUDCore
import Foundation
import IOKit
import Metal

@MainActor
final class SystemMetricsMonitor: ObservableObject {
    @Published private(set) var snapshot: SystemMetricsSnapshot = .empty

    private var pollingTask: Task<Void, Never>?
    private var isActive = false
    private let sampler = SystemMetricsSampler()

    func setActive(_ active: Bool) {
        guard isActive != active else { return }
        isActive = active
        if active {
            startPolling()
        } else {
            stopPolling()
        }
    }

    func refreshNow() {
        guard isActive else { return }
        let sampler = self.sampler
        Task.detached(priority: .utility) { [weak self] in
            let next = sampler.sample()
            await MainActor.run { [weak self] in
                guard let self, self.isActive else { return }
                if self.snapshot != next {
                    self.snapshot = next
                }
            }
        }
    }

    func stop() {
        isActive = false
        stopPolling()
    }

    private func startPolling() {
        stopPolling()
        let sampler = self.sampler
        pollingTask = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                let next = sampler.sample()
                await MainActor.run { [weak self] in
                    guard let self, self.isActive else { return }
                    if self.snapshot != next {
                        self.snapshot = next
                    }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }
}

/// Thread-safe hardware sampler wrapping Mach, IOKit, Metal, and IOHID temperature APIs.
private final class SystemMetricsSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var previousCPUSample: CPUTickSample?
    private let recommendedGPUBudgetBytes: UInt64
    private let hidClient: IOHIDTemperatureReader

    init() {
        if let device = MTLCreateSystemDefaultDevice(), device.recommendedMaxWorkingSetSize > 0 {
            self.recommendedGPUBudgetBytes = device.recommendedMaxWorkingSetSize
        } else {
            self.recommendedGPUBudgetBytes = ProcessInfo.processInfo.physicalMemory
        }
        self.hidClient = IOHIDTemperatureReader()
    }

    func sample() -> SystemMetricsSnapshot {
        let cpuPercent = sampleCPUPercent()
        let memoryPercent = sampleMemoryPercent()
        let gpu = sampleGPUStats()
        let readings = hidClient.readTemperatures()

        let temp = SystemMetricsCalculator.selectTemperature(from: readings)
        let batteryTemp = SystemMetricsCalculator.selectBatteryTemperature(from: readings)

        return SystemMetricsSnapshot(
            cpuPercent: cpuPercent,
            vramPercent: gpu.vramPercent,
            vramUsedBytes: gpu.usedBytes,
            vramAllocatedBytes: gpu.allocatedBytes,
            vramBudgetBytes: gpu.budgetBytes,
            gpuUtilizationPercent: gpu.utilizationPercent,
            memoryPercent: memoryPercent,
            temperatureCelsius: temp,
            batteryTemperatureCelsius: batteryTemp
        )
    }

    private func sampleCPUPercent() -> Double? {
        guard let current = readCPUTicks() else { return nil }

        lock.lock()
        let previous = previousCPUSample
        previousCPUSample = current
        lock.unlock()

        if let previous {
            return SystemMetricsCalculator.cpuUsagePercent(previous: previous, current: current)
        }
        // On the very first tick, sleep briefly so we have a real percentage immediately.
        Thread.sleep(forTimeInterval: 0.15)
        guard let second = readCPUTicks() else { return nil }
        lock.lock()
        previousCPUSample = second
        lock.unlock()
        return SystemMetricsCalculator.cpuUsagePercent(previous: current, current: second)
    }

    private func readCPUTicks() -> CPUTickSample? {
        var cpuCount: natural_t = 0
        var cpuInfoArray: processor_info_array_t?
        var cpuInfoCount: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfoArray,
            &cpuInfoCount
        )
        guard result == KERN_SUCCESS, let cpuInfoArray else { return nil }

        defer {
            let byteSize = vm_size_t(cpuInfoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: cpuInfoArray), byteSize)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0
        let stride = Int(CPU_STATE_MAX)
        let coreCount = Int(cpuCount)

        for core in 0..<coreCount {
            let base = core * stride
            user &+= UInt64(UInt32(bitPattern: cpuInfoArray[base + Int(CPU_STATE_USER)]))
            system &+= UInt64(UInt32(bitPattern: cpuInfoArray[base + Int(CPU_STATE_SYSTEM)]))
            idle &+= UInt64(UInt32(bitPattern: cpuInfoArray[base + Int(CPU_STATE_IDLE)]))
            nice &+= UInt64(UInt32(bitPattern: cpuInfoArray[base + Int(CPU_STATE_NICE)]))
        }

        return CPUTickSample(user: user, system: system, idle: idle, nice: nice)
    }

    private func sampleMemoryPercent() -> Double? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPointer in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPointer, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let page = UInt64(pageSize)
        let usedBytes = (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        let totalBytes = ProcessInfo.processInfo.physicalMemory
        guard totalBytes > 0 else { return nil }
        return min(max(Double(usedBytes) / Double(totalBytes) * 100.0, 0), 100)
    }

    private struct GPUStats {
        var usedBytes: UInt64?
        var allocatedBytes: UInt64?
        var budgetBytes: UInt64?
        var vramPercent: Double?
        var utilizationPercent: Double?
    }

    private func sampleGPUStats() -> GPUStats {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator") else { return GPUStats() }
        let kr = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard kr == KERN_SUCCESS else { return GPUStats() }
        defer { IOObjectRelease(iterator) }

        var maxUsed: UInt64 = 0
        var maxAlloc: UInt64 = 0
        var maxUtil: Double?
        var discreteBudget: UInt64?
        var foundPerfStats = false

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }

            guard let propertiesRef = IORegistryEntryCreateCFProperty(
                service,
                "PerformanceStatistics" as CFString,
                kCFAllocatorDefault,
                0
            ) else { continue }
            let perfDict = propertiesRef.takeRetainedValue() as? [String: Any]
            guard let perfDict else { continue }
            foundPerfStats = true

            if let inUse = uint64Value(perfDict["In use system memory"]) {
                maxUsed = max(maxUsed, inUse)
            }
            if let alloc = uint64Value(perfDict["Alloc system memory"]) {
                maxAlloc = max(maxAlloc, alloc)
            }
            if let vramFreeUsed = uint64Value(perfDict["vramUsedBytes"]) {
                maxUsed = max(maxUsed, vramFreeUsed)
            }
            if let util = doubleValue(perfDict["Device Utilization %"]) {
                maxUtil = max(maxUtil ?? 0, util)
            }
            if let totalMBRef = IORegistryEntryCreateCFProperty(
                service,
                "VRAM,totalMB" as CFString,
                kCFAllocatorDefault,
                0
            ), let totalMB = uint64Value(totalMBRef.takeRetainedValue()) {
                discreteBudget = max(discreteBudget ?? 0, totalMB * 1_048_576)
            }
        }

        guard foundPerfStats else {
            return GPUStats()
        }

        let usedBytes = maxUsed > 0 ? maxUsed : (maxAlloc > 0 ? maxAlloc : 0)
        let budgetBytes = (discreteBudget ?? 0) > 0 ? discreteBudget! : recommendedGPUBudgetBytes
        let percent = SystemMetricsCalculator.vramPercent(usedBytes: usedBytes, budgetBytes: budgetBytes)

        return GPUStats(
            usedBytes: usedBytes,
            allocatedBytes: maxAlloc > 0 ? maxAlloc : nil,
            budgetBytes: budgetBytes,
            vramPercent: percent,
            utilizationPercent: maxUtil
        )
    }

    private func uint64Value(_ value: Any?) -> UInt64? {
        if let num = value as? NSNumber {
            let signed = num.int64Value
            return signed >= 0 ? UInt64(signed) : nil
        }
        return nil
    }

    private func doubleValue(_ value: Any?) -> Double? {
        if let num = value as? NSNumber {
            return num.doubleValue
        }
        return nil
    }
}

/// Reads Apple Silicon die / thermal sensors via IOHIDEventSystemClient (no root required).
private final class IOHIDTemperatureReader: @unchecked Sendable {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias SetMatchingFn = @convention(c) (CFTypeRef, CFDictionary) -> Void
    private typealias CopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias GetFloatValueFn = @convention(c) (CFTypeRef, Int32) -> Double

    private let lock = NSLock()
    private let client: CFTypeRef?
    private let copyServicesFn: CopyServicesFn?
    private let copyPropertyFn: CopyPropertyFn?
    private let copyEventFn: CopyEventFn?
    private let getFloatValueFn: GetFloatValueFn?

    private static let hidEventTypeTemperature: Int64 = 15
    private static let temperatureFieldLevel: Int32 = 15 << 16

    init() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let createSym = dlsym(handle, "IOHIDEventSystemClientCreate"),
              let setMatchingSym = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
              let copyServicesSym = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
              let copyPropertySym = dlsym(handle, "IOHIDServiceClientCopyProperty"),
              let copyEventSym = dlsym(handle, "IOHIDServiceClientCopyEvent"),
              let getFloatSym = dlsym(handle, "IOHIDEventGetFloatValue") else {
            self.client = nil
            self.copyServicesFn = nil
            self.copyPropertyFn = nil
            self.copyEventFn = nil
            self.getFloatValueFn = nil
            return
        }

        let createFn = unsafeBitCast(createSym, to: CreateFn.self)
        let setMatchingFn = unsafeBitCast(setMatchingSym, to: SetMatchingFn.self)
        self.copyServicesFn = unsafeBitCast(copyServicesSym, to: CopyServicesFn.self)
        self.copyPropertyFn = unsafeBitCast(copyPropertySym, to: CopyPropertyFn.self)
        self.copyEventFn = unsafeBitCast(copyEventSym, to: CopyEventFn.self)
        self.getFloatValueFn = unsafeBitCast(getFloatSym, to: GetFloatValueFn.self)

        if let clientRef = createFn(kCFAllocatorDefault)?.takeRetainedValue() {
            let matching = [
                "PrimaryUsagePage": 0xFF00,
                "PrimaryUsage": 5
            ] as CFDictionary
            setMatchingFn(clientRef, matching)
            self.client = clientRef
        } else {
            self.client = nil
        }
    }

    func readTemperatures() -> [(name: String, celsius: Double)] {
        lock.lock()
        defer { lock.unlock() }

        guard let client,
              let copyServicesFn,
              let copyPropertyFn,
              let copyEventFn,
              let getFloatValueFn,
              let servicesRef = copyServicesFn(client) else {
            return []
        }

        let services = servicesRef.takeRetainedValue() as NSArray
        var readings: [(name: String, celsius: Double)] = []
        readings.reserveCapacity(services.count)

        for rawService in services {
            let service = rawService as CFTypeRef
            let name = (copyPropertyFn(service, "Product" as CFString)?.takeRetainedValue() as? String) ?? ""
            guard let eventRef = copyEventFn(service, Self.hidEventTypeTemperature, 0, 0) else { continue }
            let event = eventRef.takeRetainedValue()
            let celsius = getFloatValueFn(event, Self.temperatureFieldLevel)
            readings.append((name: name, celsius: celsius))
        }

        return readings
    }
}
