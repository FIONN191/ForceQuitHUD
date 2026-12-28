import Foundation

/// Raw cumulative CPU tick counters from `host_processor_info`.
public struct CPUTickSample: Equatable, Sendable {
    public var user: UInt64
    public var system: UInt64
    public var idle: UInt64
    public var nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    public var total: UInt64 {
        user &+ system &+ idle &+ nice
    }

    public var active: UInt64 {
        user &+ system &+ nice
    }
}

/// Snapshot of live hardware metrics displayed in the HUD panel.
public struct SystemMetricsSnapshot: Equatable, Sendable {
    public var cpuPercent: Double?
    public var vramPercent: Double?
    public var vramUsedBytes: UInt64?
    public var vramAllocatedBytes: UInt64?
    public var vramBudgetBytes: UInt64?
    public var gpuUtilizationPercent: Double?
    public var memoryPercent: Double?
    public var temperatureCelsius: Double?
    public var batteryTemperatureCelsius: Double?

    public static let empty = SystemMetricsSnapshot()

    public init(
        cpuPercent: Double? = nil,
        vramPercent: Double? = nil,
        vramUsedBytes: UInt64? = nil,
        vramAllocatedBytes: UInt64? = nil,
        vramBudgetBytes: UInt64? = nil,
        gpuUtilizationPercent: Double? = nil,
        memoryPercent: Double? = nil,
        temperatureCelsius: Double? = nil,
        batteryTemperatureCelsius: Double? = nil
    ) {
        self.cpuPercent = cpuPercent
        self.vramPercent = vramPercent
        self.vramUsedBytes = vramUsedBytes
        self.vramAllocatedBytes = vramAllocatedBytes
        self.vramBudgetBytes = vramBudgetBytes
        self.gpuUtilizationPercent = gpuUtilizationPercent
        self.memoryPercent = memoryPercent
        self.temperatureCelsius = temperatureCelsius
        self.batteryTemperatureCelsius = batteryTemperatureCelsius
    }

    public var cpuText: String {
        guard let cpuPercent else { return "--" }
        return "\(Int(cpuPercent.rounded()))%"
    }

    public var vramText: String {
        guard let vramPercent else { return "--" }
        return "\(Int(vramPercent.rounded()))%"
    }

    public var temperatureText: String {
        guard let temperatureCelsius else { return "--" }
        return "\(Int(temperatureCelsius.rounded()))°C"
    }

    public var cpuTooltip: String {
        var lines = ["CPU 占用: \(cpuText)"]
        if let memoryPercent {
            lines.append("系统内存占用: \(Int(memoryPercent.rounded()))%")
        }
        lines.append("点击打开活动监视器")
        return lines.joined(separator: "\n")
    }

    public var vramTooltip: String {
        var lines: [String] = ["显存占用: \(vramText)"]
        if let used = vramUsedBytes, let budget = vramBudgetBytes, budget > 0 {
            lines.append("已用 / 上限: \(Self.formatGB(used)) / \(Self.formatGB(budget))")
        }
        if let alloc = vramAllocatedBytes {
            lines.append("已分配: \(Self.formatGB(alloc))")
        }
        if let gpu = gpuUtilizationPercent {
            lines.append("GPU 算力: \(Int(gpu.rounded()))%")
        }
        lines.append("点击打开活动监视器")
        return lines.joined(separator: "\n")
    }

    public var temperatureTooltip: String {
        var lines: [String] = []
        if let temperatureCelsius {
            lines.append(String(format: "芯片温度: %.1f°C", temperatureCelsius))
        } else {
            lines.append("芯片温度: 暂不可读")
        }
        if let batteryTemperatureCelsius {
            lines.append(String(format: "电池温度: %.1f°C", batteryTemperatureCelsius))
        }
        lines.append("点击打开活动监视器")
        return lines.joined(separator: "\n")
    }

    public static func formatGB(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 10 {
            return String(format: "%.1f GB", gb)
        }
        return String(format: "%.2f GB", gb)
    }
}

/// Pure calculations for normalizing CPU, VRAM, and temperature sensor readings.
public enum SystemMetricsCalculator {
    public static func cpuUsagePercent(previous: CPUTickSample, current: CPUTickSample) -> Double? {
        let deltaTotal = current.total >= previous.total ? current.total - previous.total : 0
        guard deltaTotal > 0 else { return nil }
        let deltaActive = current.active >= previous.active ? current.active - previous.active : 0
        let raw = (Double(deltaActive) / Double(deltaTotal)) * 100.0
        return min(max(raw, 0), 100)
    }

    public static func vramPercent(usedBytes: UInt64, budgetBytes: UInt64) -> Double? {
        guard budgetBytes > 0 else { return nil }
        let raw = (Double(usedBytes) / Double(budgetBytes)) * 100.0
        return min(max(raw, 0), 100)
    }

    /// Selects a representative CPU/SoC temperature from raw IOHID sensor readings.
    public static func selectTemperature(from readings: [(name: String, celsius: Double)]) -> Double? {
        let valid = readings.filter { $0.celsius.isFinite && $0.celsius > 10.0 && $0.celsius < 130.0 }
        guard !valid.isEmpty else { return nil }

        let dieKeywords = ["tdie", "pacc mtr", "eacc mtr", "soc mtr", "gpu mtr"]
        let dieReadings = valid.filter { item in
            let lower = item.name.lowercased()
            return dieKeywords.contains(where: { lower.contains($0) })
        }
        if !dieReadings.isEmpty {
            return dieReadings.map(\.celsius).reduce(0, +) / Double(dieReadings.count)
        }

        let excludedKeywords = ["battery", "gas gauge", "nand"]
        let thermalReadings = valid.filter { item in
            let lower = item.name.lowercased()
            return !excludedKeywords.contains(where: { lower.contains($0) })
        }
        if !thermalReadings.isEmpty {
            return thermalReadings.map(\.celsius).reduce(0, +) / Double(thermalReadings.count)
        }

        return nil
    }

    public static func selectBatteryTemperature(from readings: [(name: String, celsius: Double)]) -> Double? {
        let valid = readings.filter { item in
            let lower = item.name.lowercased()
            return (lower.contains("battery") || lower.contains("gas gauge"))
                && item.celsius.isFinite
                && item.celsius > 0
                && item.celsius < 100
        }
        guard !valid.isEmpty else { return nil }
        return valid.map(\.celsius).reduce(0, +) / Double(valid.count)
    }
}
