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
        onScreenText: String = "",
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
            let batch = Array(capped[idx..<min(idx + 2, capped.count)])
            let includeClassification = (idx == 0)
            if let text = runOneShotInference(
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
    private func runOneShotInference(
        images: [UIImage],
        caption: String,
        transcript: String,
        onScreenText: String,
        taxonomyContext: String,
        includeClassification: Bool
    ) -> String? {
        llama_backend_init()
        defer { llama_backend_free() }

        var mparams = llama_model_default_params()
        mparams.n_gpu_layers = 99
        guard let model = llama_model_load_from_file(modelFileURL.path, mparams) else {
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
        guard let mctx = mtmd_init_from_file(mmprojFileURL.path, model, mtmdParams) else {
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

        let cleanCaption = String(caption.prefix(350)).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTranscript = String(transcript.prefix(400)).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOCR = String(onScreenText.prefix(500)).trimmingCharacters(in: .whitespacesAndNewlines)

        let prompt: String
        if includeClassification {
            prompt = """
            <|im_start|>User:\(imageMarkers)
            Caption: \(cleanCaption.isEmpty ? "None" : cleanCaption)
            Spoken Transcript: \(cleanTranscript.isEmpty ? "None (Silent / Visual-Only Video)" : cleanTranscript)
            On-Screen OCR Text: \(cleanOCR.isEmpty ? "None" : cleanOCR)
            Existing Textbook Chapters:
            \(taxonomyContext.isEmpty ? "None yet" : taxonomyContext)

            Instructions:
            1. Classify the PRIMARY subject strictly (do NOT guess AI/Tech unless genuinely about software, AI, or hardware). Reuse an exact Chapter & Subchapter above if it fits, or create an accurate new one.
            2. Extract dense, concrete MICRO-DETAILS applicable to this video's domain—especially if there is no spoken audio: exact numbers, counts, measurements/dimensions, settings/parameters, ingredients/macros, steps/sequences, part/tool names, UI labels, code syntax, formulas, prices, or visual techniques shown in the frames.
            3. List any unlinked external resources mentioned or shown on screen (GitHub repos, open-source libraries, SaaS tools, apps, AI models, websites, books, research papers, or specific products).

            Reply in this exact format:
            CATEGORY: <Chapter Name>
            SUBCATEGORY: <Subchapter Name>
            VISUALS: <detailed breakdown of actions, step-by-step mechanics, and all concrete micro-details/specs/numbers/labels seen in the frames>
            RESOURCES: <comma-separated list of Name (type: github/tool/app/model/book/product/website), or None><end_of_utterance>
            Assistant:
            """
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
        llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.2))
        llama_sampler_chain_add(sampler, llama_sampler_init_dist(42))

        let vocab = llama_model_get_vocab(model)
        var batch = llama_batch_init(512, 0, 1)
        defer { llama_batch_free(batch) }

        var outputBytes: [CChar] = []
        let maxNewTokens = includeClassification ? 420 : 280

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
