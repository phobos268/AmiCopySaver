import Foundation
import AVFoundation
import os

/// Mechanical events of the floppy drives.
enum DriveSound {
    case step(drives: Int)          // head moves one cylinder
    case seek(cylinders: Int)       // fast multi-step move (3 ms per step)
    case poll                       // empty-drive click (step out and back in)
    case insert                     // disk pushed in and latched
    case motorOn, motorOff
}

/// Synthesises the sound of Amiga DD floppy drives from scratch:
/// head steps are short noise bursts that ring a few damped resonances of the
/// drive chassis, the motor is low filtered noise pulsing with the 300 rpm
/// disk rotation. No recorded samples are used.
final class FloppySynth {
    let sampleRate: Double

    private struct Mode { var f: Double; var decay: Double; var amp: Double }
    private struct Voice {
        var t = 0                   // samples since start
        var modes: (Mode, Mode, Mode, Mode)
        var noiseAmp: Double
        var noiseDecay: Double
        var gain: Double
        var length: Int
    }
    private struct Pending { var at: Int; var kind: Int; var gain: Double }

    private var voices: [Voice] = []
    private var pending: [Pending] = []
    private var now = 0
    private var rng = SystemRandomNumberGenerator()

    // motor
    private var motorTarget = 0.0
    private var motorLevel = 0.0
    private var rot = 0.0
    private var lp1 = 0.0, lp2 = 0.0, lp3 = 0.0
    private var humPhase = 0.0

    init(sampleRate: Double = 44_100) {
        self.sampleRate = sampleRate
        voices.reserveCapacity(256)
        pending.reserveCapacity(512)
    }

    private func ms(_ v: Double) -> Int { Int(v * sampleRate / 1000) }
    private func jitter(_ v: Double, _ amount: Double) -> Double {
        v * (1 + Double.random(in: -amount...amount, using: &rng))
    }

    func trigger(_ e: DriveSound) {
        switch e {
        case .step(let drives):
            for d in 0..<max(1, drives) {
                schedule(kind: 0, after: d == 0 ? 0 : ms(Double.random(in: 0.8...2.5, using: &rng)), gain: 1)
            }
        case .seek(let n):
            // Amiga trackdisk steps every 3 ms: the clicks merge into a buzz
            for i in 0..<min(n, 80) { schedule(kind: 0, after: ms(3.0 * Double(i)), gain: 0.75) }
        case .poll:
            schedule(kind: 1, after: 0, gain: 1.1)
            schedule(kind: 1, after: ms(5), gain: 0.9)
        case .insert:
            schedule(kind: 2, after: 0, gain: 1)
            schedule(kind: 2, after: ms(110), gain: 0.5)
        case .motorOn: motorTarget = 1
        case .motorOff: motorTarget = 0
        }
    }

    private func schedule(kind: Int, after: Int, gain: Double) {
        guard pending.count < pending.capacity else { return }
        pending.append(Pending(at: now + after, kind: kind, gain: gain))
    }

    private func start(kind: Int, gain: Double) {
        guard voices.count < voices.capacity else { return }
        let v: Voice
        switch kind {
        case 1: // poll click: harder, a bit lower
            v = Voice(modes: (Mode(f: jitter(1700, 0.05), decay: 0.004, amp: 0.30),
                              Mode(f: jitter(780, 0.05), decay: 0.012, amp: 0.55),
                              Mode(f: jitter(330, 0.04), decay: 0.024, amp: 0.65),
                              Mode(f: jitter(140, 0.04), decay: 0.035, amp: 0.45)),
                      noiseAmp: 0.7, noiseDecay: 0.0009, gain: gain, length: ms(160))
        case 2: // disk insert / latch
            v = Voice(modes: (Mode(f: jitter(1100, 0.05), decay: 0.010, amp: 0.25),
                              Mode(f: jitter(520, 0.05), decay: 0.030, amp: 0.45),
                              Mode(f: jitter(210, 0.05), decay: 0.060, amp: 0.70),
                              Mode(f: jitter(85, 0.05), decay: 0.090, amp: 0.60)),
                      noiseAmp: 0.9, noiseDecay: 0.003, gain: gain, length: ms(420))
        default: // head step
            v = Voice(modes: (Mode(f: jitter(2300, 0.06), decay: 0.003, amp: 0.30),
                              Mode(f: jitter(980, 0.05), decay: 0.008, amp: 0.45),
                              Mode(f: jitter(430, 0.04), decay: 0.016, amp: 0.55),
                              Mode(f: jitter(170, 0.04), decay: 0.026, amp: 0.40)),
                      noiseAmp: 0.55, noiseDecay: 0.0007,
                      gain: gain * jitter(1, 0.12), length: ms(120))
        }
        voices.append(v)
    }

    /// Mono output, adds nothing outside -1...1.
    func render(_ out: UnsafeMutablePointer<Float>, frames: Int, volume: Float) {
        let sr = sampleRate
        let twoPi = 2 * Double.pi
        for i in 0..<frames {
            // start due events
            if !pending.isEmpty {
                var j = 0
                while j < pending.count {
                    if pending[j].at <= now {
                        start(kind: pending[j].kind, gain: pending[j].gain)
                        pending.swapAt(j, pending.count - 1)
                        pending.removeLast()
                    } else { j += 1 }
                }
            }

            var s = 0.0
            // clicks
            var k = 0
            while k < voices.count {
                let v = voices[k]
                let t = Double(v.t) / sr
                var c = 0.0
                c += v.modes.0.amp * exp(-t / v.modes.0.decay) * sin(twoPi * v.modes.0.f * t)
                c += v.modes.1.amp * exp(-t / v.modes.1.decay) * sin(twoPi * v.modes.1.f * t)
                c += v.modes.2.amp * exp(-t / v.modes.2.decay) * sin(twoPi * v.modes.2.f * t)
                c += v.modes.3.amp * exp(-t / v.modes.3.decay) * sin(twoPi * v.modes.3.f * t)
                c += v.noiseAmp * exp(-t / v.noiseDecay) * Double.random(in: -1...1, using: &rng)
                s += c * v.gain
                voices[k].t += 1
                if voices[k].t >= v.length {
                    voices.swapAt(k, voices.count - 1)
                    voices.removeLast()
                } else { k += 1 }
            }

            // motor: spin up / down, rotation pulses at 5 Hz (300 rpm)
            let tau = motorTarget > motorLevel ? 0.35 : 0.6
            motorLevel += (motorTarget - motorLevel) / (tau * sr)
            if motorLevel > 0.0005 {
                rot += 5.0 / sr; if rot > 1 { rot -= 1 }
                humPhase += (48.0 * (0.6 + 0.4 * motorLevel)) / sr; if humPhase > 1 { humPhase -= 1 }
                let n = Double.random(in: -1...1, using: &rng)
                lp1 += (n - lp1) * 0.035         // ~250 Hz rumble
                lp2 += (n - lp2) * 0.30          // ~2.5 kHz
                lp3 += (lp2 - lp3) * 0.12
                let swish = lp2 - lp3            // band around 1-2 kHz: head rubbing the disk
                let pulse = 0.75 + 0.25 * sin(twoPi * rot) + 0.1 * sin(twoPi * rot * 2)
                s += motorLevel * (1.8 * lp1 * pulse + 0.10 * swish * pulse
                                   + 0.025 * sin(twoPi * humPhase))
            }

            let y = tanh(s * 0.55) * Double(volume)
            out[i] = Float(y)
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
                emit(.motorOn)
                // recalibrate: seek out to cylinder 0
                emit(.seek(cylinders: max(lastCyl, 6)))
                lastCyl = 0
            case .done:
                emit(.motorOff)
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
