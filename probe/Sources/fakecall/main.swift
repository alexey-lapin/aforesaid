// Pretends to be a call app: holds the same kind of call marker as Teams and plays sound.
// Usage: fakecall [calls] [seconds per call] [seconds between calls] [sound file, played quietly instead of tones]
import AVFoundation
import Foundation
import IOKit.pwr_mgt

let args = CommandLine.arguments.dropFirst().compactMap(Double.init)
let calls = Int(args.first ?? 2), length = args.dropFirst().first ?? 12, pause = args.dropFirst(2).first ?? 4

let engine = AVAudioEngine()
let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
var phase: Float = 0, count = 0
let source = AVAudioSourceNode(format: format) { _, _, frames, list in
    let out = UnsafeMutableAudioBufferListPointer(list)[0].mData!.assumingMemoryBound(to: Float.self)
    for i in 0..<Int(frames) {
        // Bursts of uneven length, a little like speech.
        let talking = (count / 9600) * 7919 % 5 < 3
        phase += 2 * .pi * 300 / 48000
        if phase > 2 * .pi { phase -= 2 * .pi }
        out[i] = talking ? 0.02 * sin(phase) : 0
        count += 1
    }
    return noErr
}
let speech = try CommandLine.arguments.dropFirst(4).first.map { try AVAudioFile(forReading: URL(fileURLWithPath: $0)) }
let player = AVAudioPlayerNode()
if let speech {
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: speech.processingFormat)
    player.volume = 0.1
} else {
    engine.attach(source)
    engine.connect(source, to: engine.mainMixerNode, format: format)
}

for n in 1...max(calls, 1) {
    var id = IOPMAssertionID(0)
    IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                IOPMAssertionLevel(kIOPMAssertionLevelOn), "Call in progress" as CFString, &id)
    try engine.start()
    if let speech {
        player.scheduleFile(speech, at: nil)
        player.play()
    }
    Thread.sleep(forTimeInterval: length)
    engine.stop()
    IOPMAssertionRelease(id)
    if n < calls { Thread.sleep(forTimeInterval: pause) }
}
