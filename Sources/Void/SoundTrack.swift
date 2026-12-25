import AVFoundation
import VoidCore

/// The void's sound, played into a file instead of out loud, for checking it by measurement and for the preview film.
struct SoundTrack {
    static let rate = 48_000.0
    private(set) var left: [Float] = [], right: [Float] = []
    private var voice = VoidVoice(rate: SoundTrack.rate)

    mutating func play(_ cue: VoidVoice.Cue) { voice.play(cue) }

    /// Adds what a scene sounds like for a moment.
    mutating func follow(_ state: VoidVoice.State, for seconds: Double) {
        voice.follow(state)
        let count = Int((seconds * Self.rate).rounded()), start = left.count
        left.append(contentsOf: repeatElement(0, count: count))
        right.append(contentsOf: repeatElement(0, count: count))
        left.withUnsafeMutableBufferPointer { left in
            right.withUnsafeMutableBufferPointer { right in
                guard let left = left.baseAddress, let right = right.baseAddress else { return }
                voice.render(left: left + start, right: right + start, count: count)
            }
        }
    }

    func write(to file: URL) -> Bool {
        let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2)!
        var settings = format.settings
        settings[AVLinearPCMIsNonInterleaved] = false
        guard !left.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count)), let channels = buffer.floatChannelData,
              let out = try? AVAudioFile(forWriting: file, settings: settings) else { return false }
        buffer.frameLength = buffer.frameCapacity
        for index in left.indices {
            channels[0][index] = left[index]
            channels[1][index] = right[index]
        }
        return (try? out.write(from: buffer)) != nil
    }
}
