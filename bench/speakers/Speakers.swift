import Foundation
import FluidAudio

struct Turn: Encodable {
    let speaker: String
    let start: Float
    let end: Float

    init(_ speaker: String, _ start: Float, _ end: Float) {
        self.speaker = speaker
        self.start = start
        self.end = end
    }
}

struct Run: Encodable {
    let seconds: Double
    let elapsed: Double
    let turns: [Turn]
    let embedding: [Float]
    let unfiltered: [Turn]
}

@main struct Speakers {
    static func main() async throws {
        let args = CommandLine.arguments
        let mode = args[1]
        let root = URL(fileURLWithPath: "models", isDirectory: true)
        ModelHub.offlineMode = true
        var config = OfflineDiarizerConfig.default
        switch mode {
        case "vbx-doc", "vbx-py":
            config.segmentation.stepRatio = 0.1
            config.embedding.minSegmentDurationSeconds = 0
            if mode == "vbx-py" {
                config.Fa = 0.07
                config.postProcessing.minGapDurationSeconds = 0
            }
        case "vbx-old":
            config.clusteringThreshold = sqrt(2 - 2 * 0.7)
        default: break
        }
        let offline = OfflineDiarizerManager(config: config)
        var nemo: Nemotron3Diarizer?
        var ls: LSEENDDiarizer?
        var cam: CampPlusEmbedder?
        if let config = Nemotron3Config.preset(named: mode) {
            let directory = root.appendingPathComponent("nemotron-3-diarization-coreml")
            let models = try await Nemotron3Models.loadFromHuggingFace(config: config, cacheDirectory: root)
            nemo = Nemotron3Diarizer(config: config, models: models)
            print("Loaded", directory.lastPathComponent, config.modelFileName)
        } else if mode == "ls" || mode == "dih3" {
            let variant = mode == "ls" ? "ami" : "dih3"
            let path = "ls-eend-coreml/optimized/\(variant)/100ms/ls_eend_\(variant)_100ms.mlmodelc"
            let model = try LSEENDModel(modelURL: root.appendingPathComponent(path))
            ls = try LSEENDDiarizer(model: model)
        } else if mode == "cam" {
            cam = CampPlusEmbedder(models: try CampPlusModels.load(from: root.appendingPathComponent("campplus-coreml")))
        } else {
            precondition(mode.hasPrefix("vbx") || mode == "we")
            offline.initialize(models: try await OfflineDiarizerModels.load(from: root))
        }
        let converter = AudioConverter(sampleRate: 16000)
        let output = URL(fileURLWithPath: "results/" + mode, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for file in args.dropFirst(2) {
            let path = URL(fileURLWithPath: file)
            let audio = try converter.resampleAudioFile(path)
            let duration = Double(audio.count) / 16000
            let timed = ProcessInfo.processInfo.environment["ACCURACY"] != "1"
            let start = timed ? ProcessInfo.processInfo.systemUptime : 0
            var turns: [Turn] = []
            var unfiltered: [Turn] = []
            var embedding: [Float] = []
            if let nemo {
                nemo.reset()
                var probabilities: [Float] = []
                for i in stride(from: 0, to: audio.count, by: 5120) {
                    nemo.appendAudio(Array(audio[i..<min(i+5120, audio.count)]))
                    for chunk in try nemo.processBufferedAudio() {
                        probabilities += chunk.probabilities
                    }
                }
                for chunk in try nemo.finishStream() { probabilities += chunk.probabilities }
                let segments = Nemotron3Diarizer.segments(probabilities: probabilities,
                                                           frameCount: probabilities.count / 8)
                turns = segments.map { Turn(String($0.speakerIndex), $0.startSeconds, $0.endSeconds) }
                unfiltered = Nemotron3Diarizer.segments(probabilities: probabilities,
                    frameCount: probabilities.count / 8, minDurationSeconds: 0).map {
                        Turn(String($0.speakerIndex), $0.startSeconds, $0.endSeconds)
                }
            } else if let ls {
                ls.reset()
                for i in stride(from: 0, to: audio.count, by: 5120) {
                    _ = try ls.process(samples: audio[i..<min(i+5120, audio.count)], sourceSampleRate: 16000)
                }
                _ = try ls.finalizeSession()
                turns = ls.timeline.speakers.values.flatMap { $0.finalizedSegments }.map {
                    Turn(String($0.speakerIndex), $0.startTime, $0.endTime)
                }
            } else if let cam {
                embedding = try await cam.embed(audio: audio)
            } else if mode == "we" {
                embedding = try await offline.embedSpans(audioSource: ArrayAudioSampleSource(samples: audio),
                                                         spans: [0..<duration])[0]
            } else {
                turns = try await offline.process(audio: audio).segments.map {
                    Turn($0.speakerId, Float($0.startTimeSeconds), Float($0.endTimeSeconds))
                }
            }
            let elapsed = timed ? ProcessInfo.processInfo.systemUptime - start : 0
            let name = path.deletingPathExtension().lastPathComponent
            let result = Run(seconds: duration, elapsed: elapsed, turns: turns, embedding: embedding, unfiltered: unfiltered)
            let destination = output.appendingPathComponent(name + ".json")
            try JSONEncoder().encode(result).write(to: destination, options: .atomic)
            print(mode, name, duration, elapsed, turns.count, embedding.count)
        }
    }
}
