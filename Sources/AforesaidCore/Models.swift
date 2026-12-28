import CryptoKit
import Foundation

/// The models that turn speech into text.
public enum SpeechModel: String, Codable, CaseIterable, Sendable {
    case gigaam, parakeet
    public var files: ModelSet { self == .gigaam ? .gigaam : .parakeet }
    public var name: String { files.name }
}

public struct ModelFile: Sendable {
    /// In the folder of its set.
    public let path: String
    public let bytes: Int
    public let sha256: String
    /// Where the source keeps it, if that is another place.
    let at: String?
    init(_ path: String, _ bytes: Int, _ sha256: String, at: String? = nil) {
        self.path = path
        self.bytes = bytes
        self.sha256 = sha256
        self.at = at
    }

    public static func hash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let part = try handle.read(upToCount: 1 << 22), !part.isEmpty { hasher.update(data: part) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// One model with all its files, at the exact version we tested.
public struct ModelSet: Sendable {
    public let id: String
    public let name: String
    public let purpose: String
    /// Written into what was made with it. Results of different versions cannot be compared.
    public let version: String
    /// In the models folder. The libraries expect these names.
    public let folder: String
    /// The repository and version, below the host.
    let address: String
    /// Where models come from, unless the settings name another host with the same paths.
    public static let standardHost = "https://huggingface.co"
    public let files: [ModelFile]

    public var bytes: Int { files.reduce(0) { $0 + $1.bytes } }
    /// Checks the host again, because the settings are a file that anybody can edit.
    public func source(_ file: ModelFile, host: String?) throws -> URL {
        let host = try host.flatMap(Self.checkedHost) ?? Self.standardHost
        return URL(string: "\(host)/\(address)\(file.at ?? file.path)")!
    }
    /// The address in one way of writing, nil for the standard one. Only plain characters, so that what is shown is what is meant.
    /// It cannot change a model, because every file is checked, but it sees what is asked for.
    public static func checkedHost(_ text: String) throws -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        let form =
            /(?i:https):\/\/(?<name>[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?|\[[0-9A-Fa-f:.]+\])(?::(?<port>[0-9]{1,5}))?(?<path>(?:\/[A-Za-z0-9._~-]+)*)/
        guard let m = text.wholeMatch(of: form), !m.name.contains(".."),
            !m.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
            case let port = m.port.map({ Int($0)! }) ?? 443, (1...65535).contains(port)
        else { throw StorageError("Models need a plain https address, such as \(standardHost) or https://models.example:8443/path.") }
        let host = "https://\(m.name.lowercased())\(port == 443 ? "" : ":\(port)")\(m.path)"
        guard URL(string: host)?.host() != nil else { throw StorageError("\(host) is not a valid address.") }
        return host == standardHost ? nil : host
    }
    public func place(_ file: ModelFile, in models: URL) -> URL { models.appendingPathComponent(folder).appendingPathComponent(file.path) }

    public func isPresent(_ file: ModelFile, in models: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: place(file, in: models).path)[.size] as? Int) == file.bytes
    }
    /// All files have the right size. Whether they are right is checked before they are used.
    public func isInstalled(in models: URL) -> Bool { files.allSatisfy { isPresent($0, in: models) } }

    /// Also if it is not complete.
    public func hasFiles(in models: URL) -> Bool { files.contains { FileManager.default.fileExists(atPath: place($0, in: models).path) } }
    /// What a download still has to get.
    public func missingBytes(in models: URL) -> Int { files.filter { !isPresent($0, in: models) }.reduce(0) { $0 + $1.bytes } }

    public func check(_ file: ModelFile, in models: URL) throws {
        guard isPresent(file, in: models), try ModelFile.hash(place(file, in: models)) == file.sha256 else {
            throw StorageError("The model file \(folder)/\(file.path) is damaged. Check and repair the models in Settings.")
        }
    }
    public func check(in models: URL) throws { for file in files { try check(file, in: models) } }

    /// Only what we put there, and the folders that are empty then.
    public func remove(from models: URL) throws {
        let home = models.appendingPathComponent(folder)
        for file in files {  // before anything is gone
            var isFolder: ObjCBool = false
            let url = place(file, in: models)
            for one in [url, url.appendingPathExtension("new")]
            where FileManager.default.fileExists(atPath: one.path, isDirectory: &isFolder) && isFolder.boolValue {
                throw StorageError("\(one.path) is a folder and not ours, so nothing was removed.")
            }
        }
        var folders: Set<String> = [home.path]
        for file in files {
            let url = place(file, in: models)
            for one in [url, url.appendingPathExtension("new")] where unlink(one.path) != 0 && ![ENOENT, ENOTDIR].contains(errno) {
                // Also a folder with this name, which is not ours.
                throw StorageError("\(one.path) could not be removed: \(String(cString: strerror(errno)))")
            }
            var parent = url.deletingLastPathComponent()
            while parent.path.count > home.path.count {
                folders.insert(parent.path)
                parent.deleteLastPathComponent()
            }
        }
        for folder in folders.sorted(by: { $0.count > $1.count }) { rmdir(folder) }  // refuses if anything is left in it
    }

    /// Without these there is no transcript.
    public static let needed = [gigaam, speakers]
    /// Installed together. Everything also works without the last two.
    public static let standard = needed + [liveSpeakers, voices]
    public static let all = standard + [parakeet]
    public static func optional(_ id: String) throws -> ModelSet {
        guard let set = all.first(where: { $0.id == id && $0.isOptional }) else { throw StorageError("There is no optional model \(id).") }
        return set
    }
    public var isOptional: Bool { !Self.standard.contains { $0.id == id } }
    /// Of the standard ones, as text.
    public static let size = standard.reduce(0) { $0 + $1.bytes }.formatted(.byteCount(style: .file))
}

extension ModelSet {
    /// By Sber, MIT licence.
    public static let gigaam = ModelSet(
        id: "gigaam", name: "GigaAM v4", purpose: "Text during and after a call", version: "gigaam-v4-rnnt@81ccbcc",
        folder: "gigaam/v4-rnnt/81ccbcc769fe4ad0f33a6da6329d144072dd095c",
        address: "pantafive/gigaam-v4-rnnt-mlx/resolve/81ccbcc769fe4ad0f33a6da6329d144072dd095c/",
        files: [
            .init("LICENSE", 1061, "d02ed0afc408cb4ed5eb34b233096ad8c3db8b6751cd9385276a6725dbf92925"),
            .init("SOURCE.json", 1157, "25aef245e85b85d13bbd0f94465c7d5d5216e626e34b711566e6c0a9f22dfc25"),
            .init("gigaam.json", 37637, "6adfdbdb50aec1b579b1bb477caabe3c7196de90de06027ba33072596b60828f"),
            .init("model.safetensors", 486273806, "155ff3e9a4a5e70eb460ba4f6bed5b918358aab3b484f3adafdbc5242e798a03"),
            .init("vad/gigaam.json", 694, "086f78424cd9e2d21f16b0035fc7bf9e36b43acfe357eb5d1c3330cdbcac101d"),
            .init("vad/model.safetensors", 5378188, "51ff7f7c3f4a8710d20513bb1512a0bdeae04419e56a9482dc3455d4f7bff8c9")
        ])

    /// Better than GigaAM where several people share a track and speak English. By NVIDIA and moondream, converted by Fluid Inference,
    /// CC BY 4.0.
    public static let parakeet = ModelSet(
        id: "parakeet", name: "Parakeet Ultra", purpose: "Text after group calls in English", version: "parakeet-ultra@95eaa59",
        folder: "parakeet-ultra-coreml",
        address: "FluidInference/parakeet-ultra-coreml/resolve/95eaa59a39d4394f047a4dc5cce480388a60d1b6/",
        files: [
            .init("parakeet_vocab.json", 151122, "7ec60e05f1b24480736ec0eed40900f4626bce1fa9a60fd700ec7e2a59198735"),
            .init("Preprocessor.mlmodelc/model.mil", 28181, "4b8518a956450fec57f06c2a21bdffc26973f7f1fa6842fb38fe917f896b6b93"),
            .init("Preprocessor.mlmodelc/coremldata.bin", 486, "dbde3f2300842c1fd51ef3ff948a0bcffe65ffd2dca10707f2509f32c1d65b1d"),
            .init(
                "Preprocessor.mlmodelc/analytics/coremldata.bin", 243, "c9beeb989c8d66f8be11df59bc6df277ec76cee404f6865b46243835ef562f6d"),
            .init("Preprocessor.mlmodelc/weights/weight.bin", 491072, "129b76e3aeafa8afa3ea76d995b964b145fe83700d579f6ff42c4c38fa0968ea"),
            .init("Encoder.mlmodelc/model.mil", 1002653, "f5d601568a4171d99a314c0fe3f6bc67715da2623732a3fb566e050ea83e5848"),
            .init("Encoder.mlmodelc/coremldata.bin", 514, "397a84a4062f563cbc5f56077c674f09a61d85be5090f61d2f1932afb92ac0fe"),
            .init("Encoder.mlmodelc/analytics/coremldata.bin", 243, "d87101d824d6723cf95304da33755c3c60e762663b9ef2b0c4bd0aa166a09a0d"),
            .init("Encoder.mlmodelc/weights/weight.bin", 594211328, "315ba01f33cadbf601d43ac7f5c86208b7aa75fdaa34705c9869d5abe3521c9b"),
            .init("Decoder.mlmodelc/model.mil", 13110, "956f600207f88396017ca5c96cfa3acd5bfee60835a5b44b762e033a8fb28955"),
            .init("Decoder.mlmodelc/coremldata.bin", 560, "3b06e66768f0df7e21795f50e2b29300e33eeb1a2579dc42c695279c2d308497"),
            .init("Decoder.mlmodelc/analytics/coremldata.bin", 243, "fe92b6cfaa012abd5248c0bc877832f19807015abffc60d87b8ccc8ccb48b3b5"),
            .init("Decoder.mlmodelc/weights/weight.bin", 23604992, "02a0d219f281b9665bc10c8768649403b2eebbbf4b44c627041d948e0de11bb4"),
            .init("JointDecisionv3.mlmodelc/model.mil", 11777, "791b3c3cf3eb2079c84623fc880f6bba008d1366e5f8b03e9a8ed8bd4d7194a0"),
            .init("JointDecisionv3.mlmodelc/coremldata.bin", 592, "5e3af5a4ce686f6c237cadbd9284e10d333bc0e1546633cd0e430e6194044bc4"),
            .init(
                "JointDecisionv3.mlmodelc/analytics/coremldata.bin", 243, "68d38ca646aebafa7a9329e2efda50f5767c49e89fdb5f77f212072bb66f97c4"
            ),
            .init(
                "JointDecisionv3.mlmodelc/weights/weight.bin", 12642764, "3f310b85b82341c53ec383025ab094a4e462ee1c592e1ad7c6bfe39cff66ca25")
        ])

    private static let nemotron =
        "FluidInference/nemotron-3-diarization-coreml/resolve/25a90f97f254428d4b30374b76af9c74fdee8327/"
    public static let speakers = ModelSet(
        id: "speakers", name: "Nemotron 3", purpose: "Who is speaking", version: "nemotron3-fast128@25a90f9",
        folder: "nemotron-3-diarization-coreml", address: nemotron,
        files: [
            .init("learnable_sil_emb.bin", 2048, "d4417b3c0eabdf7c47032fac2b5b5a7ee83d819a6ddda8fd8eaf74e2b5cc4ac7"),
            .init(
                "Nemotron3Diarizer_fast128.mlmodelc/model.mil", 502794, "e7c029a46d9f327bec4c47fc34e5d32ee2cec9ce596950af0c403d05146b4ead",
                at: "monolithic/v2/Nemotron3Diarizer_fast128.mlmodelc/model.mil"),
            .init(
                "Nemotron3Diarizer_fast128.mlmodelc/coremldata.bin", 758,
                "ebcca7245d8d774305752b9f2b79433ad1858f8a06df3b326e0ae6305d981d25",
                at: "monolithic/v2/Nemotron3Diarizer_fast128.mlmodelc/coremldata.bin"),
            .init(
                "Nemotron3Diarizer_fast128.mlmodelc/analytics/coremldata.bin", 243,
                "a71e06616a3ae7bddef06ce5dfc7fe523a286e489f63a8da2fc4f1e940d560a4",
                at: "monolithic/v2/Nemotron3Diarizer_fast128.mlmodelc/analytics/coremldata.bin"),
            .init(
                "Nemotron3Diarizer_fast128.mlmodelc/weights/weight.bin", 198590592,
                "e8c90d2d0e16787a420de6805fd5b7a95c116fac0163208b5bc4d8a9ae459ca4",
                at: "monolithic/v2/Nemotron3Diarizer_fast128.mlmodelc/weights/weight.bin")
        ])
    /// Tells the others apart during a call, after one second instead of ten. Also needs the small file of the one above.
    public static let liveSpeakers = ModelSet(
        id: "live-speakers", name: "Nemotron 3 fast", purpose: "Who is speaking, during a call", version: "nemotron3-fast@25a90f9",
        folder: "nemotron-3-diarization-coreml", address: nemotron,
        files: [
            .init(
                "Nemotron3Diarizer_fast.mlmodelc/model.mil", 501600, "0ead6160e1152656f8c545b113c65d0ee3b73cb88dd96b8050039cdc58904ebf",
                at: "monolithic/v2/Nemotron3Diarizer_fast.mlmodelc/model.mil"),
            .init(
                "Nemotron3Diarizer_fast.mlmodelc/coremldata.bin", 752, "cc3b262b0ac3028a749943bfe5b2502bd0e5d12c057b0d4d1fd2a2bbf9e4f1b2",
                at: "monolithic/v2/Nemotron3Diarizer_fast.mlmodelc/coremldata.bin"),
            .init(
                "Nemotron3Diarizer_fast.mlmodelc/analytics/coremldata.bin", 243,
                "f874278778095b9abfc07106fcbd0e877a8fd5dc34444c7a74331735b41eee68",
                at: "monolithic/v2/Nemotron3Diarizer_fast.mlmodelc/analytics/coremldata.bin"),
            .init(
                "Nemotron3Diarizer_fast.mlmodelc/weights/weight.bin", 198560128,
                "5efb213341eb1d772d662d852a9a9cf9f45372a599862e16035880742c491967",
                at: "monolithic/v2/Nemotron3Diarizer_fast.mlmodelc/weights/weight.bin")
        ])
    /// Compares voices between recordings. By pyannote, WeSpeaker and BUT Speech@FIT, converted by Fluid Inference, CC BY 4.0.
    public static let voices = ModelSet(
        id: "voices", name: "WeSpeaker", purpose: "Suggesting names by voice", version: "wespeaker-community1@df2625a",
        folder: "speaker-diarization-coreml",
        address: "FluidInference/speaker-diarization-coreml/resolve/df2625ac79a7ac6b65ad868fee6d80f320da4232/",
        files: [
            .init("Embedding.mlmodelc/analytics/coremldata.bin", 243, "8d6706436639b53830b4dbe8aaf9c9a843f7f582d63e16f3cb8bb7c6ccd58682"),
            .init("Embedding.mlmodelc/coremldata.bin", 704, "4a705bac27d151d9642f37609296042a15602a42253039e0921dc9e75da7e004"),
            .init("Embedding.mlmodelc/model.mil", 78432, "22fa958aef72a561c21f874a07cbdcd30fdf40ee961c0bc2fb67c119273b46d3"),
            .init("Embedding.mlmodelc/weights/weight.bin", 13412288, "99356b2985b8d43880a657024d941d450b38820451ccff903f76ed4e52d1868b"),
            .init("FBank.mlmodelc/analytics/coremldata.bin", 243, "0e8bd3a8b82ac123580989f490e4d9245127c535857630b543311268accc3f0a"),
            .init("FBank.mlmodelc/coremldata.bin", 853, "57ac436bb0671cbb5527a339134d695f752eb77f7a18966b93c6835335595759"),
            .init("FBank.mlmodelc/model.mil", 15667, "27aaeb21569e81bdbe2eef87789f50a37cfea800039bd134448a9417de2f30ed"),
            .init("FBank.mlmodelc/weights/weight.bin", 1776896, "9e83fdd3ea78064b078069e4d9141603c61c47a27fd19e7e3142ff7476f8db36")
        ])
}
