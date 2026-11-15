import AVFoundation

/// The Brief's sound: a soft, muffled piano note when a slide comes in, then a soft, muffled click for each element that appears on a slide, synthesised live (no audio
/// files). Each click is a short sine that drops in pitch as it dies away, like a finger tapping a padded surface, with
/// a low-pass over everything. They carry no melody: a title is a slightly deeper tap, each written point a lighter
/// one, all at the same pitch, and the coverage is three tiny taps from left to right. A small room reverb keeps them
/// from sounding dry.
@MainActor
final class SlideSound {
    static let shared = SlideSound()

    private let state = ClickState()
    private let engine = AVAudioEngine()
    private let reverb = AVAudioUnitReverb()
    private var built = false
    private var running = false
    /// The cues of the slide that just came in, kept for a moment in case the sound starts a beat later than they do.
    private var pending: (cues: [Cue], date: Date)?
    private var pendingEnter: Date?
    private lazy var piano = PianoState(clicks: state)
    private let pianoReverb = AVAudioUnitReverb()

    /// A click that goes with something appearing on a slide: `delay` seconds from now, its pitch in Hz, how loud,
    /// how fast it dies away, and where it sits in the stereo field (-1 left, 1 right).
    struct Cue {
        var freq: Double
        var delay: Double
        var level: Double
        var decay: Double
        var pan: Double

        /// A headline: the deepest, longest tap.
        static func title(at delay: Double) -> Cue { Cue(freq: 210, delay: delay, level: 0.9, decay: 0.026, pan: 0) }
        /// A written point: a lighter, shorter tap, the same every time.
        static func bullet(_ index: Int, at delay: Double) -> [Cue] {
            [Cue(freq: 290, delay: delay, level: 0.6, decay: 0.016, pan: 0)]
        }
        /// The coverage: three tiny taps from the left to the right, like the bar they go with.
        static func coverage(at delay: Double) -> [Cue] {
            [-0.7, 0, 0.7].enumerated().map { index, pan in
                Cue(freq: 340, delay: delay + 0.08 * Double(index), level: 0.45, decay: 0.012, pan: pan)
            }
        }
    }

    /// A slide came in: the muffled middle C, as soon as the slide starts moving into place.
    func enter() {
        if running { piano.trigger += 1 } else { pendingEnter = Date() }
    }

    /// A slide's clicks, each timed to the element it goes with. A new slide cancels the ones still waiting.
    func cue(_ cues: [Cue]) {
        if running { state.queue(cues) } else { pending = (cues, Date()) }
    }

    private init() {
        // A route change (headphones, Bluetooth) or a call stops the engine; pick it up again if the sound is wanted.
        for name in [AVAudioSession.interruptionNotification, .AVAudioEngineConfigurationChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                   AVAudioSession.InterruptionType(rawValue: raw) == .began { return }
                MainActor.assumeIsolated {
                    guard let self, self.running, self.state.targetGain > 0, !self.engine.isRunning else { return }
                    try? AVAudioSession.sharedInstance().setActive(true)
                    try? self.engine.start()
                }
            }
        }
    }

    /// `instant` cuts the sound in or out at once instead of fading (the toggle).
    func start(instant: Bool = false) {
        state.fadeTime = instant ? 0.03 : 0.4
        guard !running else { state.targetGain = 1; return }
        do {
            let session = AVAudioSession.sharedInstance()
            // Playback, not ambient: ambient is muted by the silent switch. It still mixes with the reader's music.
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            if !built { build() }
            state.reset()
            piano.reset()
            try engine.start()
            running = true
            state.targetGain = 1
            // The sound starts a few milliseconds after the first slide's cues: play those, not older ones.
            if let pending, Date().timeIntervalSince(pending.date) < 1 { state.queue(pending.cues) }
            pending = nil
            if let pendingEnter, Date().timeIntervalSince(pendingEnter) < 1 { piano.trigger += 1 }
            pendingEnter = nil
        } catch {
            running = false
        }
    }

    func stop(instant: Bool = false) {
        guard running else { return }
        state.fadeTime = instant ? 0.03 : 0.4
        state.targetGain = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + (instant ? 0.3 : 1.2)) { [self] in
            guard state.targetGain == 0, running else { return }
            engine.stop()
            running = false
        }
    }

    private func build() {
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        state.sampleRate = rate > 0 ? rate : 48_000
        guard let format = AVAudioFormat(standardFormatWithSampleRate: state.sampleRate, channels: 2) else { return }
        let state = self.state
        let node = AVAudioSourceNode(format: format) { _, _, frames, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            state.render(frames: Int(frames), left: left, right: right)
            return noErr
        }
        reverb.loadFactoryPreset(.smallRoom)
        reverb.wetDryMix = 14
        let piano = self.piano
        piano.sampleRate = state.sampleRate
        let pianoNode = AVAudioSourceNode(format: format) { _, _, frames, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            piano.render(frames: Int(frames), left: left, right: right)
            return noErr
        }
        pianoReverb.loadFactoryPreset(.largeHall)
        pianoReverb.wetDryMix = 32
        engine.attach(pianoNode)
        engine.attach(pianoReverb)
        engine.connect(pianoNode, to: pianoReverb, format: format)
        engine.connect(pianoReverb, to: engine.mainMixerNode, format: format)
        engine.attach(node)
        engine.attach(reverb)
        engine.connect(node, to: reverb, format: format)
        engine.connect(reverb, to: engine.mainMixerNode, format: format)
        built = true
    }
}

/// The synthesiser. `render` runs on the audio thread: no allocation, no locks, only plain numbers.
private final class ClickState: @unchecked Sendable {
    // Written from the main thread, read by the audio thread (single numbers).
    var targetGain = 0.0
    var fadeTime = 0.4
    var sampleRate = 48_000.0
    private var trigger = 0
    private var pendingCount = 0
    private let pendingFreq: UnsafeMutablePointer<Double>
    private let pendingDelay: UnsafeMutablePointer<Double>
    private let pendingLevel: UnsafeMutablePointer<Double>
    private let pendingDecay: UnsafeMutablePointer<Double>
    private let pendingPan: UnsafeMutablePointer<Double>

    private static let slots = 12
    private static let maxClicks = 8

    // Audio thread only.
    private var seen = 0
    private var gain = 0.0
    private var lowL = (0.0, 0.0)
    private var lowR = (0.0, 0.0)
    private let age: UnsafeMutablePointer<Double>
    private let live: UnsafeMutablePointer<Bool>
    private let pan: UnsafeMutablePointer<Double>
    private let level: UnsafeMutablePointer<Double>
    private let freq: UnsafeMutablePointer<Double>
    private let decay: UnsafeMutablePointer<Double>

    init() {
        func make(_ count: Int) -> UnsafeMutablePointer<Double> {
            let pointer = UnsafeMutablePointer<Double>.allocate(capacity: count)
            pointer.initialize(repeating: 0, count: count)
            return pointer
        }
        pendingFreq = make(Self.maxClicks)
        pendingDelay = make(Self.maxClicks)
        pendingLevel = make(Self.maxClicks)
        pendingDecay = make(Self.maxClicks)
        pendingPan = make(Self.maxClicks)
        age = make(Self.slots)
        pan = make(Self.slots)
        level = make(Self.slots)
        freq = make(Self.slots)
        decay = make(Self.slots)
        live = .allocate(capacity: Self.slots)
        live.initialize(repeating: false, count: Self.slots)
    }

    deinit {
        [pendingFreq, pendingDelay, pendingLevel, pendingDecay, pendingPan, age, pan, level, freq, decay].forEach { $0.deallocate() }
        live.deallocate()
    }

    func reset() {
        gain = 0
        lowL = (0, 0)
        lowR = (0, 0)
        for i in 0..<Self.slots { live[i] = false }
        seen = trigger
    }

    /// Main thread: hands a slide's clicks to the audio thread.
    func queue(_ cues: [SlideSound.Cue]) {
        let count = min(cues.count, Self.maxClicks)
        for i in 0..<count {
            pendingFreq[i] = cues[i].freq
            pendingDelay[i] = cues[i].delay
            pendingLevel[i] = cues[i].level
            pendingDecay[i] = cues[i].decay
            pendingPan[i] = cues[i].pan
        }
        pendingCount = count
        trigger += 1
    }

    /// Audio thread: sets up one voice per click, each starting after its own delay.
    private func startClicks() {
        // Clicks of the previous slide that have not sounded yet no longer belong to anything on screen.
        for i in 0..<Self.slots where live[i] && age[i] < 0 { live[i] = false }
        for click in 0..<pendingCount {
            var slot = -1
            for i in 0..<Self.slots where !live[i] { slot = i; break }
            if slot < 0 {
                slot = 0
                for i in 0..<Self.slots where age[i] > age[slot] { slot = i }
            }
            age[slot] = -pendingDelay[click]
            live[slot] = true
            freq[slot] = pendingFreq[click]
            level[slot] = pendingLevel[click]
            decay[slot] = pendingDecay[click]
            pan[slot] = pendingPan[click]
        }
    }

    func render(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        let dt = 1 / sampleRate
        let twoPi = 2 * Double.pi
        let fade = 1 - exp(-dt / fadeTime)
        let cut = 1 - exp(-twoPi * 520 * dt)
        if seen != trigger { seen = trigger; startClicks() }

        for n in 0..<frames {
            gain += (targetGain - gain) * fade
            var l = 0.0
            var r = 0.0
            for v in 0..<Self.slots where live[v] {
                age[v] += dt
                let t = age[v]
                if t < 0 { continue }
                if t > 0.4 { live[v] = false; continue }
                // A sine whose pitch starts 60 % higher and settles in about 10 ms, dying away quickly: a tap.
                let phase = freq[v] * (t + 0.6 * 0.01 * (1 - exp(-t / 0.01)))
                let s = sin(twoPi * phase) * exp(-t / decay[v]) * min(t / 0.001, 1) * level[v]
                // Constant-power pan.
                let angle = (pan[v] + 1) * Double.pi / 4
                l += s * cos(angle)
                r += s * sin(angle)
            }
            // Muffled: two low-pass poles at about 520 Hz.
            lowL.0 += cut * (l - lowL.0)
            lowL.1 += cut * (lowL.0 - lowL.1)
            lowR.0 += cut * (r - lowR.0)
            lowR.1 += cut * (lowR.0 - lowR.1)
            left[n] = Float(tanh(lowL.1 * gain * 0.5))
            right[n] = Float(tanh(lowR.1 * gain * 0.5))
        }
    }
}

/// The slide-enter note: a muffled piano middle C on a node of its own, so it keeps its hall reverb while the clicks
/// keep their small room. Built the way a piano string behaves: slightly stretched partials, a hammer a fifth of the
/// way along the string, two strings a hair apart on the lower partials, upper partials dying faster, a felt thump.
private final class PianoState: @unchecked Sendable {
    var sampleRate = 48_000.0
    /// Bumped from the main thread to play the note.
    var trigger = 0
    /// Shared with the clicks: the sound's level and how fast it fades.
    unowned let clicks: ClickState

    private static let slots = 4
    private static let partials = 6
    private static let midi = 60.0

    private var seen = 0
    private var gain = 0.0
    private var lowL = (0.0, 0.0)
    private var lowR = (0.0, 0.0)
    private let age: UnsafeMutablePointer<Double>
    private let live: UnsafeMutablePointer<Bool>
    private let pFreq: UnsafeMutablePointer<Double>
    private let pAmp: UnsafeMutablePointer<Double>
    private let pRate: UnsafeMutablePointer<Double>

    init(clicks: ClickState) {
        self.clicks = clicks
        age = .allocate(capacity: Self.slots)
        age.initialize(repeating: 0, count: Self.slots)
        live = .allocate(capacity: Self.slots)
        live.initialize(repeating: false, count: Self.slots)
        pFreq = .allocate(capacity: Self.slots * Self.partials)
        pFreq.initialize(repeating: 0, count: Self.slots * Self.partials)
        pAmp = .allocate(capacity: Self.slots * Self.partials)
        pAmp.initialize(repeating: 0, count: Self.slots * Self.partials)
        pRate = .allocate(capacity: Self.slots * Self.partials)
        pRate.initialize(repeating: 0, count: Self.slots * Self.partials)
    }

    deinit {
        [age, pFreq, pAmp, pRate].forEach { $0.deallocate() }
        live.deallocate()
    }

    func reset() {
        gain = 0
        lowL = (0, 0)
        lowR = (0, 0)
        for i in 0..<Self.slots { live[i] = false }
        seen = trigger
    }

    private func startNote() {
        var slot = -1
        for i in 0..<Self.slots where !live[i] { slot = i; break }
        if slot < 0 {
            slot = 0
            for i in 0..<Self.slots where age[i] > age[slot] { slot = i }
        }
        let freq = 440 * pow(2, (Self.midi - 69) / 12)
        let ring = 4.2 * pow(2, -(Self.midi - 48) / 26)
        age[slot] = 0
        live[slot] = true
        for k in 0..<Self.partials {
            let n = Double(k + 1)
            let index = slot * Self.partials + k
            pFreq[index] = freq * n * (1 + 0.0003 * n * n).squareRoot()
            pAmp[index] = abs(sin(n * Double.pi / 5.4)) / pow(n, 0.9) * pow(0.3, Double(k))
            pRate[index] = (1 + 0.8 * Double(k)) / ring
        }
    }

    func render(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) {
        let dt = 1 / sampleRate
        let twoPi = 2 * Double.pi
        let fade = 1 - exp(-dt / clicks.fadeTime)
        let cut = 1 - exp(-twoPi * 450 * dt)
        let thump = 0.35 * 0.5 * 261.6256
        if seen != trigger { seen = trigger; startNote() }

        for n in 0..<frames {
            gain += (clicks.targetGain - gain) * fade
            var s = 0.0
            for v in 0..<Self.slots where live[v] {
                age[v] += dt
                let t = age[v]
                if t > 9 { live[v] = false; continue }
                let attack = min(t / 0.004, 1)
                let prompt = 0.65 + 0.35 * exp(-t / 0.15)
                var voice = 0.0
                for k in 0..<Self.partials {
                    let i = v * Self.partials + k
                    let strings = k < 3
                        ? 0.5 * (sin(twoPi * pFreq[i] * 0.9996 * t) + sin(twoPi * pFreq[i] * 1.0004 * t))
                        : sin(twoPi * pFreq[i] * t)
                    voice += strings * pAmp[i] * exp(-t * pRate[i])
                }
                voice += 0.35 * sin(twoPi * thump * t) * exp(-t / 0.012)
                s += voice * attack * prompt * 0.28
            }
            // Centred, then muffled: two low-pass poles at about 450 Hz.
            let side = s * 0.7071
            lowL.0 += cut * (side - lowL.0)
            lowL.1 += cut * (lowL.0 - lowL.1)
            lowR.0 += cut * (side - lowR.0)
            lowR.1 += cut * (lowR.0 - lowR.1)
            left[n] = Float(tanh(lowL.1 * gain))
            right[n] = Float(tanh(lowR.1 * gain))
        }
    }
}
