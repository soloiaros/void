import AVFoundation
import os
import VoidCore

/// Plays the void's voice. The audio hardware is only awake while there is something to hear.
@MainActor
final class VoidSound {
    /// Off, nothing plays and the hardware is left alone.
    var isOn = true {
        didSet {
            guard isOn != oldValue else { return }
            if !isOn { player.send { $0.isMuted = true } }
        }
    }

    private let player = VoidPlayer()
    private var rest: Timer?
    private var lastUse = CACurrentMediaTime(), lastFrame = CACurrentMediaTime()

    /// Waking the hardware can take half a second, so do it as soon as it may be needed.
    func wake() {
        guard isOn else { return }
        lastUse = CACurrentMediaTime()
        player.send { $0.isMuted = false }
        player.start()
        guard rest == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.restIfDone() } }
        RunLoop.main.add(timer, forMode: .common) // also while an alert or a menu is open
        rest = timer
    }

    func follow(_ state: VoidVoice.State) {
        guard isOn, rest != nil else { return }
        lastFrame = CACurrentMediaTime()
        if state.open > 0 { lastUse = lastFrame }
        player.send { $0.state = state }
    }

    func play(_ cue: VoidVoice.Cue) {
        guard isOn else { return }
        wake()
        let now = CACurrentMediaTime()
        player.send {
            $0.times[cue.rawValue] = now
            $0.counts[cue.rawValue] &+= 1
        }
    }

    /// The void is gone from the screen.
    func hush() { player.send { $0.state.open = 0 } }

    private func restIfDone() {
        // A window that closed in the middle of something has stopped saying what it does.
        if CACurrentMediaTime() - lastFrame > 0.8 { hush() }
        guard CACurrentMediaTime() - lastUse > 3, !isOn || player.isSilent else { return }
        rest?.invalidate()
        rest = nil
        player.stop()
    }
}

/// The side that runs on the audio thread, which must never wait: it takes a message when it can and otherwise carries on.
private final class VoidPlayer: @unchecked Sendable {
    struct Message {
        var state = VoidVoice.State()
        var counts = SIMD8<UInt32>(repeating: 0) // how often each cue has been asked for
        var times = SIMD8<Double>(repeating: 0)
        var delay: Float = 0                     // until what is played is heard, which is long for wireless headphones
        var isMuted = false
        var isSilent = true
    }

    private static let rate = 48_000.0
    private let messages = OSAllocatedUnfairLock(initialState: Message())
    private let engine = AVAudioEngine()
    private let hardware = DispatchQueue(label: "app.void.mac.sound", qos: .userInitiated)
    // Only on `hardware`.
    private var source: AVAudioSourceNode?
    private var isWanted = false

    // Only on the audio thread.
    private var voice = VoidVoice(rate: VoidPlayer.rate)
    private var latest = Message()
    private var heard = SIMD8<UInt32>(repeating: 0)
    private var volume: Float = 0

    init() {
        // Headphones were plugged in or taken out, which stops the engine.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self else { return }
            hardware.async { if self.isWanted, !self.engine.isRunning { self.run() } }
        }
    }

    func send(_ change: @Sendable (inout Message) -> Void) { messages.withLock(change) }
    var isSilent: Bool { messages.withLock { $0.isSilent } }

    func start() {
        hardware.async { [self] in
            isWanted = true
            if !engine.isRunning { run() }
        }
    }

    func stop() {
        hardware.async { [self] in
            isWanted = false
            engine.stop()
        }
    }

    private func run() {
        // Without anything to play on, connecting to it would bring the app down.
        let out = engine.outputNode.outputFormat(forBus: 0)
        guard out.sampleRate > 0, out.channelCount > 0 else { return }
        if source == nil {
            let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2)!
            let source = AVAudioSourceNode(format: format) { [unowned self] _, _, count, buffers in
                render(Int(count), UnsafeMutableAudioBufferListPointer(buffers))
                return noErr
            }
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
            self.source = source
        }
        // Afresh each time: the headphones may be others than the last time, with a rate of their own.
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        do { try engine.start() } catch { return NSLog("Void: no sound: \(error)") }
        let delay = Float(engine.outputNode.presentationLatency)
        messages.withLock { $0.delay = delay }
    }

    private func render(_ count: Int, _ buffers: UnsafeMutableAudioBufferListPointer) {
        guard buffers.count == 2, let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        let isSilent = voice.isSilent
        if let message = messages.withLockIfAvailable({ message -> Message in
            message.isSilent = isSilent
            return message
        }) { latest = message }
        voice.follow(latest.state)
        if latest.counts != heard {
            let now = CACurrentMediaTime()
            for cue in VoidVoice.Cue.allCases where latest.counts[cue.rawValue] != heard[cue.rawValue] {
                let late = Float(now - latest.times[cue.rawValue])
                // What falls in has to land when it is seen to, so that starts as far along as it takes to be heard in time.
                if cue == .swallow { voice.play(cue, late: late + latest.delay) } else if late < 1 { voice.play(cue) }
            }
            heard = latest.counts
        }
        voice.render(left: left, right: right, count: count)
        let goal: Float = latest.isMuted ? 0 : 1, step = (goal - volume) / Float(max(count, 1))
        for index in 0..<count {
            volume += step
            left[index] *= volume
            right[index] *= volume
        }
        volume = goal
    }
}
