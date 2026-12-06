import Foundation
import Darwin

struct VolumeInfo {
    let name: String
    let total: Int64
    let free: Int64
}

struct SystemSnapshot {
    var cpuName = ""
    var cpuTotal: Double = 0           // 0...1
    var cores: [Double] = []           // 0...1 per core
    var cpuHistory: [Double] = []      // last N samples
    var memUsed: UInt64 = 0
    var memTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    var cpuTemp: Double?
    var gpuTemp: Double?
    var ssdTemp: Double?
    var fans: [Double] = []
    var volumes: [VolumeInfo] = []
    var netIn: Double = 0              // bytes/s
    var netOut: Double = 0
    var uptime: TimeInterval = 0
    var loadAvg: [Double] = [0, 0, 0]
    var processes = 0
}

/// Samples CPU, RAM, disks, network and temperatures once per second
/// on a background queue.
final class SystemMonitor {
    private let queue = DispatchQueue(label: "amicopy.monitor", qos: .utility)
    private let lock = NSLock()
    private var _snapshot = SystemSnapshot()
    private var timer: DispatchSourceTimer?

    private var prevTicks: [[UInt32]] = []
    private var prevNet: (UInt64, UInt64, Date)?
    private var history: [Double] = []
    private var sensors: SensorReader?
    private var sampleCount = 0

    var snapshot: SystemSnapshot {
        lock.lock(); defer { lock.unlock() }
        return _snapshot
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 1.0)
        t.setEventHandler { [weak self] in self?.sample() }
        timer = t
        t.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func sample() {
        if sensors == nil { sensors = SensorReader() }
        var s = SystemSnapshot()
        s.cpuName = Self.cpuName
        let (total, cores) = cpuLoad()
        s.cpuTotal = total
        s.cores = cores
        history.append(total)
        if history.count > 120 { history.removeFirst(history.count - 120) }
        s.cpuHistory = history
        s.memUsed = memoryUsed()
        let temps = sensors?.read()
        s.cpuTemp = temps?.cpu
        s.gpuTemp = temps?.gpu
        s.ssdTemp = temps?.ssd
        s.fans = temps?.fans ?? []
        // Volumes change rarely: refresh every 10 s
        if sampleCount % 10 == 0 { s.volumes = volumes() } else { s.volumes = snapshot.volumes }
        let (inRate, outRate) = network()
        s.netIn = inRate
        s.netOut = outRate
        s.uptime = ProcessInfo.processInfo.systemUptime
        var la = [Double](repeating: 0, count: 3)
        if getloadavg(&la, 3) == 3 { s.loadAvg = la }
        let est = Int(proc_listallpids(nil, 0))
        if est > 0 {
            var pids = [pid_t](repeating: 0, count: est + 64)
            s.processes = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        }
        sampleCount += 1
        lock.lock(); _snapshot = s; lock.unlock()
    }

    // MARK: CPU

    static let cpuName: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        guard size > 0 else { return "CPU" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        return String(cString: buf).replacingOccurrences(of: "Apple ", with: "")
    }()

    private func cpuLoad() -> (Double, [Double]) {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                  &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return (0, []) }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var ticks: [[UInt32]] = []
        for i in 0..<Int(cpuCount) {
            let base = i * Int(CPU_STATE_MAX)
            ticks.append((0..<Int(CPU_STATE_MAX)).map { UInt32(bitPattern: info[base + $0]) })
        }
        defer { prevTicks = ticks }
        guard prevTicks.count == ticks.count else { return (0, Array(repeating: 0, count: ticks.count)) }

        var cores: [Double] = []
        var busyAll: Double = 0, totalAll: Double = 0
        for (now, prev) in zip(ticks, prevTicks) {
            let d = (0..<Int(CPU_STATE_MAX)).map { Double(now[$0] &- prev[$0]) }
            let idle = d[Int(CPU_STATE_IDLE)]
            let total = d.reduce(0, +)
            let busy = total - idle
            cores.append(total > 0 ? busy / total : 0)
            busyAll += busy
            totalAll += total
        }
        return (totalAll > 0 ? busyAll / totalAll : 0, cores)
    }

    // MARK: Memory

    private func memoryUsed() -> UInt64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let page = UInt64(vm_kernel_page_size)
        // Same formula as Activity Monitor's "Memory Used"
        let app = UInt64(stats.internal_page_count) &- UInt64(stats.purgeable_count)
        return (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }

    // MARK: Volumes

    private func volumes() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey,
                                      .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeAvailableCapacityKey, .volumeIsBrowsableKey]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys,
                                                               options: [.skipHiddenVolumes]) else { return [] }
        var result: [VolumeInfo] = []
        for url in urls {
            guard let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.volumeIsBrowsable != false,
                  let total = v.volumeTotalCapacity, total > 0 else { continue }
            let free = v.volumeAvailableCapacityForImportantUsage ?? Int64(v.volumeAvailableCapacity ?? 0)
            result.append(VolumeInfo(name: v.volumeName ?? url.lastPathComponent,
                                     total: Int64(total), free: free))
        }
        return result
    }

    // MARK: Network

    private func network() -> (Double, Double) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }
        var inBytes: UInt64 = 0, outBytes: UInt64 = 0
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = p {
            defer { p = ifa.pointee.ifa_next }
            guard let addr = ifa.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  let data = ifa.pointee.ifa_data else { continue }
            let name = String(cString: ifa.pointee.ifa_name)
            if name.hasPrefix("lo") { continue }
            let d = data.assumingMemoryBound(to: if_data.self).pointee
            inBytes += UInt64(d.ifi_ibytes)
            outBytes += UInt64(d.ifi_obytes)
        }
        let now = Date()
        defer { prevNet = (inBytes, outBytes, now) }
        guard let (pi, po, pt) = prevNet else { return (0, 0) }
        let dt = now.timeIntervalSince(pt)
        guard dt > 0 else { return (0, 0) }
        // 32-bit counters may wrap: ignore negative deltas
        let di = inBytes >= pi ? Double(inBytes - pi) : 0
        let dout = outBytes >= po ? Double(outBytes - po) : 0
        return (di / dt, dout / dt)
    }
}

/// Reads temperatures and fan speeds from the SMC (Intel + Apple Silicon),
/// falling back to the IOHID temperature sensors.
final class SensorReader {
    private var cpuKeys: [String] = []
    private var gpuKeys: [String] = []
    private var ssdKeys: [String] = []
    private var fanKeys: [String] = []

    init() {
        discover()
    }

    private func plausible(_ v: Double) -> Bool {
        // Ignore unused sensors and constant placeholders (whole numbers like 40.0 / 0.0)
        v > 10 && v < 125 && v != v.rounded()
    }

    private func discover() {
        let max = 1024
        var keyBuf = [CChar](repeating: 0, count: max * 5)
        var vals = [Double](repeating: 0, count: max)
        let n = Int(sb_smc_list(CChar(UInt8(ascii: "T")), &keyBuf, &vals, Int32(max)))
        for i in 0..<n {
            let key = keyBuf.withUnsafeBufferPointer { String(cString: $0.baseAddress! + i * 5) }
            guard plausible(vals[i]) else { continue }
            if key.hasPrefix("Tp") || key.hasPrefix("Te") || key.hasPrefix("TC") {
                cpuKeys.append(key)
            } else if key.hasPrefix("Tg") || key.hasPrefix("TG") {
                gpuKeys.append(key)
            } else if key.hasPrefix("TH") {
                ssdKeys.append(key)
            }
        }
        for i in 0..<10 {
            var v: Double = 0
            if sb_smc_read("F\(i)Ac", &v) == 1 { fanKeys.append("F\(i)Ac") } else { break }
        }
    }

    private func average(_ keys: [String]) -> Double? {
        var sum = 0.0, count = 0.0
        for k in keys {
            var v: Double = 0
            if sb_smc_read(k, &v) == 1, v > 5, v < 125 { sum += v; count += 1 }
        }
        return count > 0 ? sum / count : nil
    }

    struct Reading { var cpu: Double?; var gpu: Double?; var ssd: Double?; var fans: [Double] }

    func read() -> Reading {
        var r = Reading(cpu: average(cpuKeys), gpu: average(gpuKeys), ssd: average(ssdKeys), fans: [])
        for k in fanKeys {
            var v: Double = 0
            if sb_smc_read(k, &v) == 1 { r.fans.append(v) }
        }
        if r.cpu == nil || r.ssd == nil { hidFallback(&r) }
        return r
    }

    /// IOHID sensors (Apple Silicon): "PMU tdie*" = SoC die, "NAND*" = SSD, "GPU*" = GPU.
    private func hidFallback(_ r: inout Reading) {
        let max = 256
        var names = [CChar](repeating: 0, count: max * 64)
        var vals = [Double](repeating: 0, count: max)
        let n = Int(sb_read_temperatures(&names, &vals, Int32(max)))
        var die: [Double] = [], nand: [Double] = [], gpu: [Double] = []
        for i in 0..<n {
            let name = names.withUnsafeBufferPointer { String(cString: $0.baseAddress! + i * 64) }
            if name.contains("tdie") || name.contains("pACC") || name.contains("eACC") { die.append(vals[i]) }
            else if name.contains("NAND") { nand.append(vals[i]) }
            else if name.contains("GPU") { gpu.append(vals[i]) }
        }
        func avg(_ a: [Double]) -> Double? { a.isEmpty ? nil : a.reduce(0, +) / Double(a.count) }
        if r.cpu == nil { r.cpu = avg(die) }
        if r.gpu == nil { r.gpu = avg(gpu) }
        if r.ssd == nil { r.ssd = avg(nand) }
    }
}
