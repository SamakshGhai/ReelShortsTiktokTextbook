import Foundation
import UIKit
#if canImport(LlamaSwift)
import LlamaSwift
#endif

enum LocalModelOption: String, CaseIterable, Identifiable {
    case smolVLM2_2_2B = "smolvlm2_2_2b"
    case smolVLM2_500M = "smolvlm2_500m"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .smolVLM2_2_2B:
            return "SmolVLM2-2.2B (Vision + Text • ~1.7 GB)"
        case .smolVLM2_500M:
            return "SmolVLM2-500M (Fast Vision + Text • ~636 MB)"
        }
    }

    var modelFilename: String {
        switch self {
        case .smolVLM2_2_2B:
            return "SmolVLM2-2.2B-Instruct-Q4_K_M.gguf"
        case .smolVLM2_500M:
            return "SmolVLM2-500M-Video-Instruct-Q8_0.gguf"
        }
    }

    var modelURL: URL {
        switch self {
        case .smolVLM2_2_2B:
            return URL(string: "https://huggingface.co/ggml-org/SmolVLM2-2.2B-Instruct-GGUF/resolve/main/SmolVLM2-2.2B-Instruct-Q4_K_M.gguf")!
        case .smolVLM2_500M:
            return URL(string: "https://huggingface.co/ggml-org/SmolVLM2-500M-Video-Instruct-GGUF/resolve/main/SmolVLM2-500M-Video-Instruct-Q8_0.gguf")!
        }
    }

    var mmprojFilename: String {
        switch self {
        case .smolVLM2_2_2B:
            return "mmproj-SmolVLM2-2.2B-Instruct-Q8_0.gguf"
        case .smolVLM2_500M:
            return "mmproj-SmolVLM2-500M-Video-Instruct-f16.gguf"
        }
    }

    var mmprojURL: URL {
        switch self {
        case .smolVLM2_2_2B:
            return URL(string: "https://huggingface.co/ggml-org/SmolVLM2-2.2B-Instruct-GGUF/resolve/main/mmproj-SmolVLM2-2.2B-Instruct-Q8_0.gguf")!
        case .smolVLM2_500M:
            return URL(string: "https://huggingface.co/ggml-org/SmolVLM2-500M-Video-Instruct-GGUF/resolve/main/mmproj-SmolVLM2-500M-Video-Instruct-f16.gguf")!
        }
    }

    var minModelBytes: Int64 {
        switch self {
        case .smolVLM2_2_2B: return 500_000_000
        case .smolVLM2_500M: return 200_000_000
        }
    }

    var minMmprojBytes: Int64 {
        switch self {
        case .smolVLM2_2_2B: return 100_000_000
        case .smolVLM2_500M: return 80_000_000
        }
    }

    var projSizeLabel: String {
        switch self {
        case .smolVLM2_2_2B: return "~593 MB"
        case .smolVLM2_500M: return "~199 MB"
        }
    }
}

final class SmolVLM2Engine: @unchecked Sendable {
    static let shared = SmolVLM2Engine()
    private let selectedModelKey = "selected_local_model_id"

    private init() {}

    var selectedModel: LocalModelOption {
        get {
            let raw = UserDefaults.standard.string(forKey: selectedModelKey) ?? LocalModelOption.smolVLM2_2_2B.rawValue
            return LocalModelOption(rawValue: raw) ?? .smolVLM2_2_2B
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: selectedModelKey)
        }
    }

    var modelsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func modelFileURL(for option: LocalModelOption) -> URL {
        modelsDirectory.appendingPathComponent(option.modelFilename)
    }

    func mmprojFileURL(for option: LocalModelOption) -> URL {
        modelsDirectory.appendingPathComponent(option.mmprojFilename)
    }

    func isModelReady(_ option: LocalModelOption? = nil) async -> Bool {
        let target = option ?? selectedModel
        let fm = FileManager.default
        let mURL = modelFileURL(for: target)
        let pURL = mmprojFileURL(for: target)

        guard fm.fileExists(atPath: mURL.path),
              fm.fileExists(atPath: pURL.path) else {
            return false
        }
        let modelSize = (try? fm.attributesOfItem(atPath: mURL.path)[.size] as? Int64) ?? 0
        let projSize = (try? fm.attributesOfItem(atPath: pURL.path)[.size] as? Int64) ?? 0
        return modelSize > target.minModelBytes && projSize > target.minMmprojBytes
    }

    func deleteDownloadedWeights(for option: LocalModelOption) {
        try? FileManager.default.removeItem(at: modelFileURL(for: option))
        try? FileManager.default.removeItem(at: mmprojFileURL(for: option))
    }

    func downloadModels(progressHandler: @escaping @Sendable (String) -> Void) async throws {
        try await downloadWeights(for: selectedModel, progressHandler: progressHandler)
    }

    func downloadWeights(
        for option: LocalModelOption? = nil,
        progressHandler: @escaping @Sendable (String) -> Void
    ) async throws {
        let target = option ?? selectedModel
        let fm = FileManager.default
        let destModelURL = modelFileURL(for: target)
        let destProjURL = mmprojFileURL(for: target)

        let existingModelSize = (try? fm.attributesOfItem(atPath: destModelURL.path)[.size] as? Int64) ?? 0
        if existingModelSize <= target.minModelBytes {
            try? fm.removeItem(at: destModelURL)
            progressHandler("Downloading \(target.displayName) in background (safe to lock phone)...")
            _ = try await BackgroundDownloadManager.shared.downloadFile(from: target.modelURL, to: destModelURL)
        }

        let existingProjSize = (try? fm.attributesOfItem(atPath: destProjURL.path)[.size] as? Int64) ?? 0
        if existingProjSize <= target.minMmprojBytes {
            try? fm.removeItem(at: destProjURL)
            progressHandler("Downloading Vision Projector (\(target.projSizeLabel)) in background...")
            _ = try await BackgroundDownloadManager.shared.downloadFile(from: target.mmprojURL, to: destProjURL)
        }

        progressHandler("\(target.displayName) ready on-device.")
    }

    func describeKeyframes(
        _ images: [UIImage],
        caption: String = "",
        transcript: String = "",
        onScreenText: String = "",
        taxonomyContext: String = ""
    ) async -> String {
        let activeOption = selectedModel
        guard !images.isEmpty else { return "" }
        guard await isModelReady(activeOption) else {
            return "_\(activeOption.displayName) not downloaded yet — tap 'Download Selected Model' in the app._"
        }

        #if canImport(LlamaSwift)
        // Use 6 keyframes (3 batches of 2 frames) for both Vision models so micro-details stay equally dense
        let capped = Array(images.prefix(6))
        var chunkDescriptions: [String] = []
        var idx = 0
        while idx < capped.count {
            let batch = Array(capped[idx..<min(idx + 2, capped.count)])
            let includeClassification = (idx == 0)
            if let text = runVisionInference(
                option: activeOption,
                images: batch,
                caption: caption,
                transcript: transcript,
                onScreenText: onScreenText,
                taxonomyContext: taxonomyContext,
                includeClassification: includeClassification
            ), !text.isEmpty {
                chunkDescriptions.append(text)
            }
            idx += 2
        }
        return chunkDescriptions.joined(separator: "\n\n")
        #else
        return "_LlamaSwift runtime not linked in build._"
        #endif
    }

    #if canImport(LlamaSwift)
    private func extractHighSignalTokens(from corpus: String) -> String {
        let pattern = #"\b(?:\d+(?:\.\d+)?(?:/\d+)?\s*(?:mm|cm|m|in|inch|ft|g|kg|mg|ml|l|oz|lb|lbs|%|x|fps|hz|khz|mhz|ghz|gb|tb|mb|w|v|amp|amps|deg|°|s|sec|min|mins|hr|hrs|reps|sets|cal|kcal|px)?|[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+|--[a-z0-9-]+)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return ""
        }
        let range = NSRange(corpus.startIndex..., in: corpus)
        var seen = Set<String>()
        var hits: [String] = []
        for match in regex.matches(in: corpus, range: range) {
            if let r = Range(match.range, in: corpus) {
                let token = String(corpus[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                let key = token.lowercased()
                if token.count >= 2 && !seen.contains(key) {
                    seen.insert(key)
                    hits.append(token)
                }
            }
        }
        return hits.prefix(35).joined(separator: ", ")
    }

    private func buildInstructionPrompt(
        caption: String,
        transcript: String,
        onScreenText: String,
        taxonomyContext: String,
        imageMarkers: String
    ) -> String {
        let cleanCaption = String(caption.prefix(500)).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTranscript = String(transcript.prefix(700)).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOCR = String(onScreenText.prefix(1000)).trimmingCharacters(in: .whitespacesAndNewlines)
        let extractedSpecs = extractHighSignalTokens(from: "\(cleanCaption)\n\(cleanTranscript)\n\(cleanOCR)")

        return """
        <|im_start|>User:\(imageMarkers)
        Caption: \(cleanCaption.isEmpty ? "None" : cleanCaption)
        Spoken Transcript: \(cleanTranscript.isEmpty ? "None (Silent / Visual-Only Video)" : cleanTranscript)
        Timestamped On-Screen Text (OCR):
        \(cleanOCR.isEmpty ? "None" : cleanOCR)
        Detected Numbers, Specs & Slugs: \(extractedSpecs.isEmpty ? "None" : extractedSpecs)
        Existing Textbook Chapters:
        \(taxonomyContext.isEmpty ? "None yet" : taxonomyContext)

        Instructions:
        1. Classify the PRIMARY subject strictly (do NOT guess AI/Tech unless genuinely about software, AI, or hardware). Reuse an exact Chapter & Subchapter above if it fits, or create an accurate new one.
        2. Preserve EVERY concrete micro-detail shown in the frames, OCR timeline, and transcript: exact numbers, counts, measurements/dimensions, settings/parameters, ingredients/macros, chronological step-by-step sequence, part/tool names, UI labels, code/CLI commands, formulas, prices, or techniques.
        3. List any unlinked external resources mentioned or shown (GitHub repos, open-source libraries, SaaS tools, apps, AI models, websites, books, research papers, or specific products).

        Reply in this exact format:
        CATEGORY: <Chapter Name>
        SUBCATEGORY: <Subchapter Name>
        VISUALS:
        - **Core Concept:** <1-2 sentence technical overview>
        - **Step-by-Step Breakdown:** <chronological steps using timestamps/sequences>
        - **Exact Specs, Numbers & Parameters:** <every measurement, count, setting, ingredient, command, or part/tool name>
        RESOURCES: <comma-separated list of Name (type: github/tool/app/model/book/product/website), or None><end_of_utterance>
        Assistant:
        """
    }

    private func runVisionInference(
        option: LocalModelOption,
        images: [UIImage],
        caption: String,
        transcript: String,
        onScreenText: String,
        taxonomyContext: String,
        includeClassification: Bool
    ) -> String? {
        let projURL = mmprojFileURL(for: option)

        llama_backend_init()
        defer { llama_backend_free() }

        var mparams = llama_model_default_params()
        mparams.n_gpu_layers = 99
        guard let model = llama_model_load_from_file(modelFileURL(for: option).path, mparams) else {
            return nil
        }
        defer { llama_model_free(model) }

        var cparams = llama_context_default_params()
        cparams.n_ctx = 4096
        cparams.n_batch = 512
        cparams.n_ubatch = 512
        cparams.n_threads = 4
        cparams.n_threads_batch = 4
        guard let lctx = llama_init_from_model(model, cparams) else {
            return nil
        }
        defer { llama_free(lctx) }

        var mtmdParams = mtmd_context_params_default()
        mtmdParams.use_gpu = true
        mtmdParams.n_threads = 4
        guard let mctx = mtmd_init_from_file(projURL.path, model, mtmdParams) else {
            return nil
        }
        defer { mtmd_free(mctx) }

        var bitmaps: [OpaquePointer?] = []
        defer {
            for bmp in bitmaps {
                if let bmp { mtmd_bitmap_free(bmp) }
            }
        }

        for img in images {
            if let bmp = makeBitmap(from: img) {
                bitmaps.append(bmp)
            }
        }
        guard !bitmaps.isEmpty else { return nil }

        let marker = String(cString: mtmd_default_marker())
        let imageMarkers = Array(repeating: marker, count: bitmaps.count).joined(separator: "\n")

        let prompt: String
        if includeClassification {
            prompt = buildInstructionPrompt(
                caption: caption,
                transcript: transcript,
                onScreenText: onScreenText,
                taxonomyContext: taxonomyContext,
                imageMarkers: imageMarkers
            )
        } else {
            prompt = """
            <|im_start|>User:\(imageMarkers)
            Extract every concrete micro-detail and step progression visible in these subsequent frames: exact counts, measurements, settings/values, ingredients, UI menus, code/commands, part names, labels, and specific actions. Also note any additional GitHub repos, tools, apps, or named products shown.<end_of_utterance>
            Assistant:
            """
        }

        guard let chunks = mtmd_input_chunks_init() else { return nil }
        defer { mtmd_input_chunks_free(chunks) }

        let tokenizeStatus: Int32 = prompt.withCString { cPrompt in
            var textInput = mtmd_input_text(
                text: cPrompt,
                text_len: Int(strlen(cPrompt)),
                add_special: true,
                parse_special: true
            )
            return bitmaps.withUnsafeBufferPointer { buf in
                mtmd_tokenize(mctx, chunks, &textInput, buf.baseAddress, buf.count)
            }
        }
        guard tokenizeStatus == 0 else { return nil }

        var nPast: llama_pos = 0
        let evalStatus = mtmd_helper_eval_chunks(
            mctx,
            lctx,
            chunks,
            nPast,
            0,
            Int32(cparams.n_batch),
            true,
            &nPast
        )
        guard evalStatus == 0 else { return nil }

        let sparams = llama_sampler_chain_default_params()
        guard let sampler = llama_sampler_chain_init(sparams) else { return nil }
        defer { llama_sampler_free(sampler) }
        llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.15))
        llama_sampler_chain_add(sampler, llama_sampler_init_dist(42))

        let vocab = llama_model_get_vocab(model)
        var batch = llama_batch_init(512, 0, 1)
        defer { llama_batch_free(batch) }

        var outputBytes: [CChar] = []
        let maxNewTokens = includeClassification ? 500 : 320

        for _ in 0..<maxNewTokens {
            let token = llama_sampler_sample(sampler, lctx, -1)
            if llama_vocab_is_eog(vocab, token) {
                break
            }

            var buf = [CChar](repeating: 0, count: 128)
            let len = llama_token_to_piece(vocab, token, &buf, Int32(buf.count), 0, true)
            if len > 0 {
                outputBytes.append(contentsOf: buf.prefix(Int(len)))
            }

            batch.n_tokens = 1
            batch.token[0] = token
            batch.pos[0] = nPast
            batch.n_seq_id[0] = 1
            batch.seq_id[0]![0] = 0
            batch.logits[0] = 1

            if llama_decode(lctx, batch) != 0 {
                break
            }
            nPast += 1
        }

        outputBytes.append(0)
        return String(cString: outputBytes)
            .replacingOccurrences(of: "<end_of_utterance>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func makeBitmap(from image: UIImage) -> OpaquePointer? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var rgba = [UInt8](repeating: 0, count: height * bytesPerRow)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: &rgba,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) {
            rgb[i * 3] = rgba[i * 4]
            rgb[i * 3 + 1] = rgba[i * 4 + 1]
            rgb[i * 3 + 2] = rgba[i * 4 + 2]
        }

        return rgb.withUnsafeBufferPointer { buf in
            mtmd_bitmap_init(UInt32(width), UInt32(height), buf.baseAddress)
        }
    }
    #endif
}
