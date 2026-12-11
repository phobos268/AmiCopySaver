import Foundation
import AVFoundation
import os

/// Mechanical events of the floppy drives.
enum DriveSound {
    case step(drives: Int)          // head moves one cylinder
    case seek(cylinders: Int)       // fast multi-step move (3 ms per step)
    case poll                       // empty-drive click (step out and back in)
    case insert                     // disk pushed in and latched
    case eject
}

/// Plays real recordings of an Amiga 600 floppy drive (CC0, asie on
/// opengameart.org), cut by Tools/prepare_sounds.py: single head steps,
/// seek bursts, disk insert and eject.
final class FloppySynth {
    let sampleRate: Double

    final class Bank {
        var steps: [[Float]] = []
        var seeks: [[Float]] = []
        var insert: [Float] = []
        var eject: [Float] = []
        var rate: Double = 44_100

        static let shared = Bank.load()

        private static func read(_ url: URL) -> ([Float], Double)? {
            guard let f = try? AVAudioFile(forReading: url),
                  let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat,
                                             frameCapacity: AVAudioFrameCount(f.length)),
                  (try? f.read(into: buf)) != nil,
                  let ch = buf.floatChannelData else { return nil }
            return (Array(UnsafeBufferPointer(start: ch[0], count: Int(buf.frameLength))),
                    f.processingFormat.sampleRate)
        }

        private static func load() -> Bank {
            let b = Bank()
            let bundle = Bundle(for: Bank.self)
            let urls = (bundle.urls(forResourcesWithExtension: "wav", subdirectory: "Sounds") ?? [])
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for url in urls {
                guard let (data, rate) = read(url) else { continue }
                b.rate = rate
                let name = url.deletingPathExtension().lastPathComponent
                if name.hasPrefix("step") { b.steps.append(data) }
                else if name.hasPrefix("seek") { b.seeks.append(data) }
                else if name == "insert" { b.insert = data }
                else if name == "eject" { b.eject = data }
            }
            return b
        }
    }

    private struct Voice { var sample: Int; var pos: Double; var gain: Float }
    private struct Pending { var at: Int; var sample: Int; var gain: Float }

    private let bank: Bank
    private var table: [[Float]] = []          // 0 insert, 1 eject, then seeks, then steps
    private var seekRange = 0..<0, stepRange = 0..<0
    private let step: Double                   // source samples per output sample
    private var voices: [Voice] = []
    private var pending: [Pending] = []
    private var now = 0

    init(sampleRate: Double = 44_100) {
        self.sampleRate = sampleRate
        bank = Bank.shared
        step = bank.rate / sampleRate
        table = [bank.insert, bank.eject]
        seekRange = table.count..<(table.count + bank.seeks.count); table += bank.seeks
        stepRange = table.count..<(table.count + bank.steps.count); table += bank.steps
        voices.reserveCapacity(64)
        pending.reserveCapacity(256)
    }

    private func ms(_ v: Double) -> Int { Int(v * sampleRate / 1000) }

    private func randomStep() -> Int? { stepRange.isEmpty ? nil : Int.random(in: stepRange) }

    /// A recorded seek burst whose length fits roughly n cylinders (~5 ms per step).
    private func seekClip(for n: Int) -> Int? {
        guard !seekRange.isEmpty else { return nil }
        let want = Double(n) * 0.005 * bank.rate
        let ranked = seekRange.sorted { abs(Double(table[$0].count) - want) < abs(Double(table[$1].count) - want) }
        return ranked[Int.random(in: 0..<min(3, ranked.count))]
    }

    func trigger(_ e: DriveSound) {
        switch e {
        case .step(let drives):
            for d in 0..<max(1, drives) {
                if let s = randomStep() {
                    schedule(s, after: d == 0 ? 0 : ms(Double.random(in: 1...3)), gain: 0.9)
                }
            }
        case .seek(let n):
            if let s = seekClip(for: n) { schedule(s, after: 0, gain: 1) }
        case .poll:
            if let a = randomStep(), let b = randomStep() {
                schedule(a, after: 0, gain: 1)
                schedule(b, after: ms(6), gain: 0.8)
            }
        case .insert: if !table[0].isEmpty { schedule(0, after: 0, gain: 0.9) }
        case .eject: if !table[1].isEmpty { schedule(1, after: 0, gain: 0.9) }
        }
    }

    private func schedule(_ sample: Int, after: Int, gain: Float) {
        guard pending.count < pending.capacity else { return }
        pending.append(Pending(at: now + after, sample: sample, gain: gain))
    }

    func render(_ out: UnsafeMutablePointer<Float>, frames: Int, volume: Float) {
        for i in 0..<frames {
            if !pending.isEmpty {
                var j = 0
                while j < pending.count {
                    if pending[j].at <= now {
                        if voices.count < voices.capacity {
                            voices.append(Voice(sample: pending[j].sample, pos: 0, gain: pending[j].gain))
                        }
                        pending.swapAt(j, pending.count - 1)
                        pending.removeLast()
                    } else { j += 1 }
                }
            }
            var s: Float = 0
            var k = 0
            while k < voices.count {
                let data = table[voices[k].sample]
                let p = voices[k].pos
                let idx = Int(p)
                if idx + 1 < data.count {
                    let f = Float(p - Double(idx))
                    s += (data[idx] * (1 - f) + data[idx + 1] * f) * voices[k].gain
                    voices[k].pos += step
                    k += 1
                } else {
                    voices.swapAt(k, voices.count - 1)
                    voices.removeLast()
                }
            }
            out[i] = tanhf(s) * volume
            now += 1
        }
    }
}

private let soundLog = Logger(subsystem: "local.amicopy", category: "sound")

/// Plays the synthesiser through AVAudioEngine. One engine for all screens.
final class FloppySoundEngine {
    static let shared = FloppySoundEngine()

    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private let synth: FloppySynth
    private let queue = OSAllocatedUnfairLock<[DriveSound]>(initialState: [])
    private let vol = OSAllocatedUnfairLock<Float>(initialState: 0.5)
    private(set) var running = false

    private init() {
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        synth = FloppySynth(sampleRate: rate > 0 ? rate : 44_100)
    }

    var volume: Float {
        get { vol.withLock { $0 } }
        set { vol.withLock { $0 = max(0, min(1, newValue)) } }
    }

    func post(_ e: DriveSound) {
        guard running else { return }
        queue.withLock { if $0.count < 256 { $0.append(e) } }
    }

    func start() {
        guard !running else { return }
        if source == nil {
            let fmt = AVAudioFormat(standardFormatWithSampleRate: synth.sampleRate, channels: 1)!
            let synth = self.synth, queue = self.queue, vol = self.vol
            let node = AVAudioSourceNode(format: fmt) { _, _, frameCount, abl in
                if let events = queue.withLockIfAvailable({ q -> [DriveSound] in let e = q; q.removeAll(keepingCapacity: true); return e }) {
                    for e in events { synth.trigger(e) }
                }
                let v = vol.withLockIfAvailable { $0 } ?? 0.5
                let buffers = UnsafeMutableAudioBufferListPointer(abl)
                guard let data = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
                synth.render(data, frames: Int(frameCount), volume: v)
                for b in buffers.dropFirst() {
                    b.mData?.copyMemory(from: data, byteCount: Int(b.mDataByteSize))
                }
                return noErr
            }
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: fmt)
            source = node
        }
        do {
            try engine.start()
            running = true
            soundLog.log("audio started, \(self.synth.sampleRate, privacy: .public) Hz")
        } catch {
            running = false
            soundLog.error("audio start failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stop() {
        guard running else { return }
        running = false
        engine.stop()
    }
}

/// Turns state changes of the copy simulation into drive sounds.
final class SoundDirector {
    private var lastPhase: CopySimulator.Phase = .insertDisk
    private var lastCyl = 0
    private var lastErrors = 0
    private var pollTimer = 0.0
    private let emit: (DriveSound) -> Void

    init(emit: @escaping (DriveSound) -> Void) { self.emit = emit }

    func update(sim: CopySimulator, dt: Double) {
        let phase = sim.phase
        if phase != lastPhase {
            switch phase {
            case .reading where lastPhase == .insertDisk:
                emit(.insert)
                // recalibrate: seek out to cylinder 0
                emit(.seek(cylinders: max(lastCyl, 6)))
                lastCyl = 0
            case .done:
                emit(.eject)
            default: break
            }
            lastPhase = phase
        }

        switch phase {
        case .reading, .writing, .verifying:
            let cyl = sim.currentCylinder
            let d = abs(cyl - lastCyl)
            if d == 1 {
                emit(.step(drives: phase == .reading ? 1 : 2))
            } else if d > 1 {
                emit(.seek(cylinders: d))
            }
            lastCyl = cyl
            if sim.totalErrors != lastErrors {
                // read error: trackdisk retries by moving the head away and back
                emit(.seek(cylinders: 2))
            }
        case .insertDisk:
            // the famous click of an empty Amiga drive
            pollTimer += dt
            if pollTimer >= 1.05 { pollTimer = 0; emit(.poll) }
        case .done:
            pollTimer = 0
        }
        lastErrors = sim.totalErrors
    }
}
