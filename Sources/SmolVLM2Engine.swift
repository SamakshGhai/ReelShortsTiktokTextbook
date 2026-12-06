import Foundation
import UIKit
#if canImport(LlamaSwift)
import LlamaSwift
#endif

actor SmolVLM2Engine {
    static let shared = SmolVLM2Engine()

    static let modelFileName = "SmolVLM2-2.2B-Instruct-Q4_K_M.gguf"
    static let mmprojFileName = "mmproj-SmolVLM2-2.2B-Instruct-Q8_0.gguf"

    static let modelDownloadURL = URL(string: "https://huggingface.co/ggml-org/SmolVLM2-2.2B-Instruct-GGUF/resolve/main/SmolVLM2-2.2B-Instruct-Q4_K_M.gguf")!
    static let mmprojDownloadURL = URL(string: "https://huggingface.co/ggml-org/SmolVLM2-2.2B-Instruct-GGUF/resolve/main/mmproj-SmolVLM2-2.2B-Instruct-Q8_0.gguf")!

    private var modelsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("SmolVLM2Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var modelPath: URL { modelsDirectory.appendingPathComponent(Self.modelFileName) }
    var mmprojPath: URL { modelsDirectory.appendingPathComponent(Self.mmprojFileName) }

    func isModelReady() -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: modelPath.path) && fm.fileExists(atPath: mmprojPath.path)
    }

    func downloadModels(progress: @Sendable @escaping (String) -> Void) async throws {
        if !FileManager.default.fileExists(atPath: modelPath.path) {
            progress("Downloading SmolVLM2-2.2B Q4_K_M (~1.11 GB)...")
            let (tmp, _) = try await URLSession.shared.download(from: Self.modelDownloadURL)
            try? FileManager.default.removeItem(at: modelPath)
            try FileManager.default.moveItem(at: tmp, to: modelPath)
        }
        if !FileManager.default.fileExists(atPath: mmprojPath.path) {
            progress("Downloading SmolVLM2-2.2B mmproj (~593 MB)...")
            let (tmp, _) = try await URLSession.shared.download(from: Self.mmprojDownloadURL)
            try? FileManager.default.removeItem(at: mmprojPath)
            try FileManager.default.moveItem(at: tmp, to: mmprojPath)
        }
        progress("SmolVLM2-2.2B ready on-device.")
    }

    /// Processes keyframes in chunks of 2 (matching PC pipeline) and releases weights immediately afterward
    func describeKeyframes(_ images: [UIImage]) async -> String {
        guard !images.isEmpty else { return "" }
        guard isModelReady() else {
            return "_SmolVLM2-2.2B weights not downloaded yet — tap 'Download SmolVLM2-2.2B' in the app._"
        }

        #if canImport(LlamaSwift)
        let capped = Array(images.prefix(6))
        var chunkDescriptions: [String] = []
        var idx = 0
        while idx < capped.count {
            let batch = Array(capped[idx..<min(idx + 2, capped.count)])
            if let text = runOneShotInference(images: batch), !text.isEmpty {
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
    private func runOneShotInference(images: [UIImage]) -> String? {
        llama_backend_init()
        defer { llama_backend_free() }

        // 1. Load model with OS mmap (no mlock) so iOS streams weights and drops RAM to 0 MB after call
        var mparams = llama_model_default_params()
        mparams.use_mmap = true
        mparams.use_mlock = false
        mparams.n_gpu_layers = 99

        guard let model = llama_model_load_from_file(modelPath.path, mparams) else { return nil }
        defer { llama_model_free(model) }

        // 2. Quantized KV cache (-ctk q8_0 -ctv q8_0) & 2048 context window matching PC optimization
        var cparams = llama_context_default_params()
        cparams.n_ctx = 2048
        cparams.n_batch = 512
        cparams.n_ubatch = 512
        cparams.type_k = GGML_TYPE_Q8_0
        cparams.type_v = GGML_TYPE_Q8_0
        let threads = Int32(max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
        cparams.n_threads = threads
        cparams.n_threads_batch = threads

        guard let lctx = llama_init_from_model(model, cparams) else { return nil }
        defer { llama_free(lctx) }

        var mtmdParams = mtmd_context_params_default()
        mtmdParams.use_gpu = true
        mtmdParams.n_threads = threads

        guard let mctx = mtmd_init_from_file(mmprojPath.path, model, mtmdParams) else { return nil }
        defer { mtmd_free(mctx) }

        // 3. Convert UIImages to RGB bitmaps for mtmd
        var bitmaps: [OpaquePointer] = []
        defer { bitmaps.forEach { mtmd_bitmap_free($0) } }

        for img in images {
            guard let rgb = extractRGBBytes(from: img) else { continue }
            let bmp = rgb.bytes.withUnsafeBufferPointer { ptr -> OpaquePointer? in
                guard let base = ptr.baseAddress else { return nil }
                return mtmd_bitmap_init(UInt32(rgb.width), UInt32(rgb.height), base)
            }
            if let bmp { bitmaps.append(bmp) }
        }
        guard !bitmaps.isEmpty else { return nil }

        let marker = String(cString: mtmd_default_marker())
        let imageMarkers = Array(repeating: marker, count: bitmaps.count).joined(separator: "\n")
        let prompt = """
        <|im_start|>User:\(imageMarkers)
        Describe clearly and concretely what is happening in these video frames: identify specific objects, vehicles/models, tools, UI screens, actions, and any visible text.<end_of_utterance>
        Assistant:
        """

        let chunks = mtmd_input_chunks_init()
        defer { mtmd_input_chunks_free(chunks) }

        var constBitmaps: [OpaquePointer?] = bitmaps.map { Optional($0) }
        let tokStatus: Int32 = prompt.withCString { cPrompt in
            var inputText = mtmd_input_text(text: cPrompt, add_special: true, parse_special: true)
            return constBitmaps.withUnsafeMutableBufferPointer { buf in
                mtmd_tokenize(mctx, chunks, &inputText, buf.baseAddress, bitmaps.count)
            }
        }
        guard tokStatus == 0 else { return nil }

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

        // 4. Generate up to 420 tokens (matching PC -n 420 cap)
        let vocab = llama_model_get_vocab(model)
        let sparams = llama_sampler_chain_default_params()
        guard let sampler = llama_sampler_chain_init(sparams) else { return nil }
        defer { llama_sampler_free(sampler) }
        llama_sampler_chain_add(sampler, llama_sampler_init_temp(0.2))
        llama_sampler_chain_add(sampler, llama_sampler_init_dist(42))

        var output = ""
        var batch = llama_batch_init(1, 0, 1)
        defer { llama_batch_free(batch) }

        for _ in 0..<420 {
            let token = llama_sampler_sample(sampler, lctx, -1)
            if llama_vocab_is_eog(vocab, token) { break }

            var pieceBuf = [CChar](repeating: 0, count: 256)
            let len = llama_token_to_piece(vocab, token, &pieceBuf, Int32(pieceBuf.count), 0, false)
            if len > 0 {
                let bytes = pieceBuf.prefix(Int(len)).map { UInt8(bitPattern: $0) }
                output += String(decoding: bytes, as: UTF8.self)
            }

            batch.n_tokens = 1
            batch.token[0] = token
            batch.pos[0] = nPast
            batch.n_seq_id[0] = 1
            if let seqIds = batch.seq_id, let seq0 = seqIds[0] { seq0[0] = 0 }
            batch.logits[0] = 1
            nPast += 1

            if llama_decode(lctx, batch) != 0 { break }
        }

        return output
            .replacingOccurrences(of: "<end_of_utterance>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractRGBBytes(from image: UIImage) -> (width: Int, height: Int, bytes: [UInt8])? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width
        let height = cgImage.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var rgb = [UInt8](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) {
            rgb[i * 3] = rgba[i * 4]
            rgb[i * 3 + 1] = rgba[i * 4 + 1]
            rgb[i * 3 + 2] = rgba[i * 4 + 2]
        }
        return (width, height, rgb)
    }
    #endif
}
