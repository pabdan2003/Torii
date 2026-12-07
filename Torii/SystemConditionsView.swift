import IOKit
import SwiftUI

struct SystemConditionsView: View {
    @State private var cpu: Double?
    @State private var memory: Double?
    @State private var gpu: Double?
    @State private var thermal = ProcessInfo.processInfo.thermalState

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Estado del Mac")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            meter("CPU", icon: "cpu", usage: cpu, help: "Carga total de la CPU")
            meter("RAM", icon: "memorychip", usage: memory, help: "Uso estimado de la memoria física")
            meter("GPU", icon: "display", usage: gpu, help: gpu == nil ? "El controlador no comunica el uso de la GPU" : "Actividad de la GPU informada por el controlador")
            HStack(spacing: 7) {
                Label("Térmico", systemImage: "thermometer.medium")
                Spacer(minLength: 4)
                Text(thermalLabel).fontWeight(.medium)
            }
            .foregroundStyle(thermal == .critical ? Color.red : thermal == .serious ? Color.orange : .secondary)
            .accessibilityElement(children: .combine)
            .help("Estado térmico de macOS")
        }
        .font(.caption)
        .padding(11)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
        .task {
            var previousCPU: CPUTicks?
            while !Task.isCancelled {
                let host = mach_host_self()
                let sample = CPUTicks(host: host)
                cpu = previousCPU.flatMap { sample?.usage(since: $0) }
                previousCPU = sample
                memory = memoryUsage(host: host)
                mach_port_deallocate(mach_task_self_, host)
                gpu = gpuUsage()
                thermal = ProcessInfo.processInfo.thermalState
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var thermalLabel: String {
        switch thermal {
        case .nominal: "Normal"
        case .fair: "Moderado"
        case .serious: "Alto"
        case .critical: "Crítico"
        @unknown default: "Sin datos"
        }
    }

    private func meter(_ name: String, icon: String, usage: Double?, help: String) -> some View {
        let value = usage?.formatted(.percent.precision(.fractionLength(0))) ?? "—"
        return HStack(spacing: 7) {
            Label(name, systemImage: icon)
                .frame(minWidth: 45, alignment: .leading)
            if let usage {
                ProgressView(value: usage).controlSize(.small).accessibilityHidden(true)
            } else {
                Spacer(minLength: 0)
            }
            Text(value)
                .monospacedDigit()
                .frame(minWidth: 34, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(usage == nil ? "Sin datos" : value)
        .help(help)
    }
}

struct CPUTicks {
    let user: UInt32
    let system: UInt32
    let idle: UInt32
    let nice: UInt32

    init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }

    init?(host: host_t) {
        var stats = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = stats.cpu_ticks
        self.init(user: user, system: system, idle: idle, nice: nice)
    }

    func usage(since previous: Self) -> Double? {
        let busy = Double(user &- previous.user) + Double(system &- previous.system) + Double(nice &- previous.nice)
        let total = busy + Double(idle &- previous.idle)
        return total > 0 ? busy / total : nil
    }
}

private func memoryUsage(host: host_t) -> Double? {
    var stats = vm_statistics64_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: stats) / MemoryLayout<integer_t>.stride)
    let result = withUnsafeMutablePointer(to: &stats) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(host, HOST_VM_INFO64, $0, &count)
        }
    }
    let physical = ProcessInfo.processInfo.physicalMemory
    guard result == KERN_SUCCESS, physical > 0 else { return nil }
    let appPages = max(0, Double(stats.internal_page_count) - Double(stats.purgeable_count))
    let usedPages = appPages + Double(stats.wire_count) + Double(stats.compressor_page_count)
    return min(1, usedPages * Double(getpagesize()) / Double(physical))
}

private func gpuUsage() -> Double? {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
        return nil
    }
    defer { IOObjectRelease(iterator) }

    // shortcut: Driver statistics are optional. Switch to a documented utilization API when macOS exposes one.
    var busiest: Double?
    var service = IOIteratorNext(iterator)
    while service != 0 {
        let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any]
        if let percent = (stats?["Device Utilization %"] as? NSNumber)?.doubleValue, (0...100).contains(percent) {
            busiest = max(busiest ?? 0, percent / 100)
        }
        IOObjectRelease(service)
        service = IOIteratorNext(iterator)
    }
    return busiest
}
