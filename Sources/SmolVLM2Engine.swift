import Foundation
import UIKit
#if canImport(LlamaSwift)
import LlamaSwift
#endif

final class SmolVLM2Engine: @unchecked Sendable {
    static let shared = SmolVLM2Engine()

    private let modelFilename = "SmolVLM2-2.2B-Instruct-Q4_K_M.gguf"
    private let mmprojFilename = "mmproj-SmolVLM2-2.2B-Instruct-Q8_0.gguf"

    private let modelURL = URL(string: "https://huggingface.co/ggml-org/SmolVLM2-2.2B-Instruct-GGUF/resolve/main/SmolVLM2-2.2B-Instruct-Q4_K_M.gguf")!
    private let mmprojURL = URL(string: "https://huggingface.co/ggml-org/SmolVLM2-2.2B-Instruct-GGUF/resolve/main/mmproj-SmolVLM2-2.2B-Instruct-Q8_0.gguf")!

    private init() {}

    var modelsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var modelFileURL: URL { modelsDirectory.appendingPathComponent(modelFilename) }
    var mmprojFileURL: URL { modelsDirectory.appendingPathComponent(mmprojFilename) }

    func isModelReady() async -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: modelFileURL.path),
              fm.fileExists(atPath: mmprojFileURL.path) else {
            return false
        }
        let modelSize = (try? fm.attributesOfItem(atPath: modelFileURL.path)[.size] as? Int64) ?? 0
        let projSize = (try? fm.attributesOfItem(atPath: mmprojFileURL.path)[.size] as? Int64) ?? 0
        return modelSize > 500_000_000 && projSize > 100_000_000
    }

    func downloadModels(progressHandler: @escaping @Sendable (String) -> Void) async throws {
        try await downloadWeights(progressHandler: progressHandler)
    }

    func downloadWeights(progressHandler: @escaping @Sendable (String) -> Void) async throws {
        if !FileManager.default.fileExists(atPath: modelFileURL.path) {
            progressHandler("Downloading SmolVLM2-2.2B Q4_K_M (~1.11 GB)...")
            let (tmpModel, _) = try await URLSession.shared.download(from: modelURL)
            try? FileManager.default.removeItem(at: modelFileURL)
            try FileManager.default.moveItem(at: tmpModel, to: modelFileURL)
        }

        if !FileManager.default.fileExists(atPath: mmprojFileURL.path) {
            progressHandler("Downloading SmolVLM2-2.2B mmproj (~593 MB)...")
            let (tmpProj, _) = try await URLSession.shared.download(from: mmprojURL)
            try? FileManager.default.removeItem(at: mmprojFileURL)
            try FileManager.default.moveItem(at: tmpProj, to: mmprojFileURL)
        }

        progressHandler("SmolVLM2-2.2B ready on-device.")
    }

    func describeKeyframes(
        _ images: [UIImage],
        caption: String = "",
        transcript: String = "",
        taxonomyContext: String = ""
    ) async -> String {
        guard !images.isEmpty else { return "" }
        guard await isModelReady() else {
            return "_SmolVLM2-2.2B weights not downloaded yet — tap 'Download SmolVLM2-2.2B Weights' in the app._"
        }

        #if canImport(LlamaSwift)
        let capped = Array(images.prefix(6))
        var chunkDescriptions: [String] = []
        var idx = 0
        while idx < capped.count {
