import Foundation

/// State of one floppy track in the track map.
enum TrackState: UInt8 {
    case empty, reading, read, writing, written, verifying, ok, error
}

/// Simulates a classic Amiga disk copier: 80 cylinders x 2 heads,
/// read a batch of cylinders into the buffer, write them to the target
/// drives, verify, next batch. Also invents files that are "copied".
final class CopySimulator {
    static let cylinders = 80
    static let heads = 2
    static let trackCount = cylinders * heads
    static let bytesPerTrack = 11 * 512   // 5632 bytes, AmigaDOS DD

    enum Phase: String {
        case insertDisk = "WAITING"
        case reading = "READING"
        case writing = "WRITING"
        case verifying = "VERIFYING"
        case done = "COMPLETE"
    }

    struct FakeFile { let name: String; let size: Int }

    private(set) var tracks = [TrackState](repeating: .empty, count: trackCount)
    private(set) var phase: Phase = .insertDisk
    private(set) var cursor = 0                 // track index being processed
    private(set) var diskName = ""
    private(set) var diskNumber = 0
    private(set) var disksCopied = 0
    private(set) var errorsThisDisk = 0
    private(set) var totalErrors = 0
    private(set) var diskElapsed: Double = 0
    private(set) var message = "Insert SOURCE disk in DF0:"
    /// Error code shown in the track map (0 = none). Kept if the error was permanent.
    private(set) var errorCodes = [UInt8](repeating: 0, count: trackCount)
    private var errorTicks = 0
    private(set) var log: [String] = []
    private(set) var bytesCopied = 0
    private(set) var totalBytes = 0
    private(set) var files: [FakeFile] = []
    private(set) var fileIndex = 0

    private var timer: Double = 0
    private var batchStart = 0          // first track of current batch
    private var batchEnd = 0            // one past last track of current batch
    private let batchTracks = 40        // 20 cylinders fit in the buffer
    private var retrying = false

    // Speed in seconds per track
    private let tRead = 0.085
    private let tWrite = 0.11
    private let tVerify = 0.065

    var currentCylinder: Int { min(cursor, Self.trackCount - 1) / 2 }
    var currentHead: Int { min(cursor, Self.trackCount - 1) % 2 }
    var currentFile: FakeFile? { fileIndex < files.count ? files[fileIndex] : nil }

    /// Bytes of current file already copied (0...size).
    var currentFileProgress: Double {
        guard let f = currentFile, f.size > 0 else { return 0 }
        let before = files[..<fileIndex].reduce(0) { $0 + $1.size }
        return min(1, max(0, Double(bytesCopied - before) / Double(f.size)))
    }

    /// Overall progress 0...1 (read+write+verify of all tracks).
    var progress: Double {
        let done = tracks.reduce(0.0) { acc, t in
            switch t {
            case .read, .writing: return acc + 1
            case .written, .verifying: return acc + 2
            case .ok: return acc + 3
            default: return acc
            }
        }
        return done / Double(Self.trackCount * 3)
    }

    /// Which drive LEDs are lit: [DF0, DF1, DF2]
    var driveActivity: [Bool] {
        switch phase {
        case .reading: return [true, false, false]
        case .writing, .verifying: return [false, true, true]
        default: return [false, false, false]
        }
    }

    // MARK: - Simulation

    func step(dt: Double) {
        timer += dt
        if phase != .insertDisk && phase != .done { diskElapsed += dt }

        switch phase {
        case .insertDisk:
            if timer > 2.5 { timer = 0; startNewDisk() }
        case .reading:
            while timer >= tRead && phase == .reading { timer -= tRead; tickRead() }
        case .writing:
            while timer >= tWrite && phase == .writing { timer -= tWrite; tickWrite() }
        case .verifying:
            while timer >= tVerify && phase == .verifying { timer -= tVerify; tickVerify() }
        case .done:
            if timer > 4.0 {
                timer = 0
                phase = .insertDisk
                tracks = [TrackState](repeating: .empty, count: Self.trackCount)
                errorCodes = [UInt8](repeating: 0, count: Self.trackCount)
                message = "Insert next SOURCE disk in DF0:"
                addLog("Remove disks.")
            }
        }
    }

    private func startNewDisk() {
        diskNumber += 1
        diskName = Self.diskNames.randomElement()!
        errorsThisDisk = 0
        diskElapsed = 0
        bytesCopied = 0
        files = Self.makeFiles()
        totalBytes = files.reduce(0) { $0 + $1.size }
        fileIndex = 0
        tracks = [TrackState](repeating: .empty, count: Self.trackCount)
        errorCodes = [UInt8](repeating: 0, count: Self.trackCount)
        addLog("Disk #\(diskNumber) \"\(diskName)\" in DF0:")
        beginBatch(at: 0)
    }

    private func beginBatch(at track: Int) {
        batchStart = track
        batchEnd = min(Self.trackCount, track + batchTracks)
        cursor = batchStart
        phase = .reading
        tracks[cursor] = .reading
        message = "Reading cylinders \(batchStart / 2)-\(batchEnd / 2 - 1) from DF0: into buffer"
    }

    private func tickRead() {
        if tracks[cursor] == .error {
            errorTicks -= 1
            if errorTicks > 0 { return }
            if Double.random(in: 0..<1) < 0.3 {
                // permanent error: the code stays red in the track map
                retrying = false
                tracks[cursor] = .read
                advanceRead()
            } else {
                errorCodes[cursor] = 0
                tracks[cursor] = .reading     // retry
            }
            return
        }
        if !retrying && Double.random(in: 0..<1) < 0.008 {
            tracks[cursor] = .error
            errorCodes[cursor] = UInt8.random(in: 1...8)
            errorTicks = 8
            retrying = true
            errorsThisDisk += 1
            totalErrors += 1
            addLog(String(format: "Read error %d on cyl %02d head %d", errorCodes[cursor], cursor / 2, cursor % 2))
            return
        }
        retrying = false
        tracks[cursor] = .read
        advanceRead()
    }

    private func advanceRead() {
        cursor += 1
        if cursor < batchEnd {
            tracks[cursor] = .reading
        } else {
            phase = .writing
            cursor = batchStart
            tracks[cursor] = .writing
            message = "Writing cylinders \(batchStart / 2)-\(batchEnd / 2 - 1) on DF1: DF2:"
        }
    }

    private func tickWrite() {
        tracks[cursor] = .written
        advanceFiles(by: Self.bytesPerTrack)
        cursor += 1
        if cursor < batchEnd {
            tracks[cursor] = .writing
        } else {
            phase = .verifying
            cursor = batchStart
            tracks[cursor] = .verifying
            message = "Verifying cylinders \(batchStart / 2)-\(batchEnd / 2 - 1) on DF1: DF2:"
        }
    }

    private func tickVerify() {
        tracks[cursor] = .ok
        cursor += 1
        if cursor < batchEnd {
            tracks[cursor] = .verifying
        } else if batchEnd < Self.trackCount {
            beginBatch(at: batchEnd)
        } else {
            // finish remaining files
            advanceFiles(by: totalBytes)
            phase = .done
            disksCopied += 1
            timer = 0
            let t = Int(diskElapsed)
            message = "Copy complete! \(errorsThisDisk) error(s), time \(t / 60):" + String(format: "%02d", t % 60)
            addLog("Disk #\(diskNumber) copied and verified.")
        }
    }

    private func advanceFiles(by bytes: Int) {
        let scaled = Int(Double(bytes) * Double(totalBytes) / Double(Self.trackCount * Self.bytesPerTrack))
        bytesCopied = min(totalBytes, bytesCopied + max(scaled, 1))
        var cumulative = files[..<fileIndex].reduce(0) { $0 + $1.size }
        while fileIndex < files.count && bytesCopied >= cumulative + files[fileIndex].size {
            let f = files[fileIndex]
            cumulative += f.size
            let name = f.name.count > 30 ? String(f.name.prefix(29)) + "~" : f.name
            addLog(name.padding(toLength: 31, withPad: " ", startingAt: 0)
                   + String(format: "%7d  OK", f.size))
            fileIndex += 1
        }
    }

    private func addLog(_ s: String) {
        log.append(s)
        if log.count > 40 { log.removeFirst(log.count - 40) }
    }

    // MARK: - Fake content

    static let diskNames = [
        "System Disk", "Extras", "Fonts", "Demo Disk 12", "Music Disk 3",
        "Utilities", "Paint Pro", "Tracker Modules", "Sources", "Backup 1993",
        "Mega Demo", "Disk Mag #7", "Sound Samples", "Graphics", "Games Vol 4",
        "Copy Party", "Assembler", "Fish Disk 42", "Workdisk", "Raytracer",
    ]

    static let dirs = ["C", "Libs", "Devs", "S", "L", "Fonts", "Prefs", "Utilities",
                       "Modules", "Pics", "Docs", "Sources", "Samples", "Tools", "System"]

    static let names: [String: [String]] = [
        "C": ["Dir", "List", "Copy", "Delete", "Rename", "Assign", "MakeDir", "Info", "Ed",
              "Execute", "Run", "Echo", "Wait", "Install", "Format", "DiskCopy", "Protect", "Type"],
        "Libs": ["diskfont.library", "mathffp.library", "icon.library", "translator.library",
                 "mathieeedoubbas.library", "version.library", "req.library", "arp.library"],
        "Devs": ["serial.device", "parallel.device", "printer.device", "narrator.device",
                 "system-configuration", "keymaps/d", "keymaps/usa1", "clipboard.device"],
        "S": ["Startup-Sequence", "Startup-II", "Shell-Startup", "SPAT", "DPAT", "CLI-Startup"],
        "L": ["Ram-Handler", "Port-Handler", "Disk-Validator", "Shell-Seg", "Aux-Handler"],
        "Fonts": ["topaz/11", "topaz.font", "garnet/9", "ruby/12", "sapphire/14", "emerald/17", "diamond/20"],
        "Prefs": ["Preferences", "Printer", "Serial", "Pointer", "Palette", "Overscan"],
        "Utilities": ["Clock", "Notepad", "Calculator", "More", "Say", "CMD", "GraphicDump"],
        "Modules": ["mod.spacetrip", "mod.overload", "mod.dreamland", "mod.blue_sky",
                    "mod.cyberriders", "mod.galaxy", "mod.sundown", "mod.retrowave"],
        "Pics": ["sunset.iff", "dragon.ilbm", "logo.iff", "planet.ham", "tiger.iff", "landscape.ham"],
        "Docs": ["ReadMe", "Install.doc", "History.txt", "Manual.guide", "Greetings.txt"],
        "Sources": ["main.asm", "copper.s", "blitter.s", "music.c", "scroller.asm", "startup.i"],
        "Samples": ["bass.8svx", "snare.8svx", "kick.raw", "voice.8svx", "strings.iff"],
        "Tools": ["DiskMaster", "Packer", "Cruncher", "MemMon", "SysInfo", "Hex-Editor"],
        "System": ["SetMap", "FastMemFirst", "DiskChange", "InitPrinter", "NoFastMem"],
    ]

    static func makeFiles() -> [FakeFile] {
        var result: [FakeFile] = []
        var total = 0
        let target = Int.random(in: 600_000...860_000)
        var used = Set<String>()
        while total < target {
            let dir = dirs.randomElement()!
            guard let base = names[dir]?.randomElement() else { continue }
            let path = "\(dir)/\(base)"
            if used.contains(path) { if used.count > 80 { break } else { continue } }
            used.insert(path)
            let size: Int
            switch dir {
            case "Modules", "Pics", "Samples": size = Int.random(in: 20_000...140_000)
            case "Docs", "S", "Sources": size = Int.random(in: 300...12_000)
            default: size = Int.random(in: 1_200...38_000)
            }
            result.append(FakeFile(name: path, size: size))
            total += size
        }
        return result
    }
}
