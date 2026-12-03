import SwiftUI
import AppIntents
import UniformTypeIdentifiers

@MainActor
final class PipelineViewModel: ObservableObject {
    @AppStorage("tg_bot_token") var botToken: String = ""
    @AppStorage("selected_destination") var selectedDestinationRaw: String = DestinationTarget.autoDetect.rawValue
    @AppStorage("selected_batch_size") var selectedBatchSize: Int = 1

    @Published var linkedVaultName: String = "Not Linked"
    @Published var creatorHandleInput: String = ""
    @Published var statusLog: [String] = ["Ready (Login-Free + Anti-Rate-Limit Mode)."]
    @Published var isProcessing: Bool = false
    @Published var showFolderPicker: Bool = false
    @Published var queue: [QueuedReelItem] = []

    private let writer = ObsidianVaultWriter()
    private let inference = SequentialInferenceEngine()

    init() {
        if let url = writer.resolveVaultURL() {
            linkedVaultName = url.lastPathComponent
        }
    }

    func log(_ message: String) {
        statusLog.insert("[\(Date().formatted(date: .omitted, time: .shortened))] \(message)", at: 0)
    }

    func handleFolderSelection(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                try writer.saveVaultBookmark(url: url)
                linkedVaultName = url.lastPathComponent
                log("Linked Obsidian folder: \(url.lastPathComponent)")
            } catch {
                log("Bookmark error: \(error.localizedDescription)")
            }
        case .failure(let error):
            log("Folder picker error: \(error.localizedDescription)")
        }
    }

    func syncTelegramNow() async {
        guard !botToken.isEmpty else {
            log("Missing Telegram Bot Token.")
            return
        }
        guard !isProcessing else { return }
        isProcessing = true
        defer { isProcessing = false }

        let poller = TelegramPoller(token: botToken)
        do {
            let updates = try await poller.fetchUpdates()
            var flushNow = false

            for update in updates {
                if let cb = update.callbackQuery, let data = cb.data, let chatId = cb.message?.chat.id {
                    await poller.answerCallback(id: cb.id)
                    if data.hasPrefix("dest:") {
                        let chosen = String(data.dropFirst(5))
                        selectedDestinationRaw = chosen
                        for idx in queue.indices {
                            queue[idx].destination = DestinationTarget(rawValue: chosen) ?? .autoDetect
                        }
                        await poller.sendBatchKeyboard(chatId: chatId, text: "Destination: \(chosen). Choose batch size:")
                    } else if data.hasPrefix("batch:") {
                        let count = Int(data.dropFirst(6)) ?? 1
                        selectedBatchSize = count
                        await poller.sendMessage(chatId: chatId, text: "Batch target set to \(count). Queued: \(queue.count)/\(count).")
                        if queue.count >= count { flushNow = true }
                    }
                }

                if let msg = update.message, let text = msg.text {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed == "/run" {
                        flushNow = true
                    } else if trimmed.hasPrefix("@") {
                        await compileCreator(handle: trimmed, notifyChatId: msg.chat.id, poller: poller)
                    } else if let url = extractFirstURL(in: trimmed) {
                        let dest = DestinationTarget(rawValue: selectedDestinationRaw) ?? .autoDetect
                        queue.append(QueuedReelItem(url: url, destination: dest))
                        log("Queued Reel (\(queue.count)/\(selectedBatchSize))")
                        await poller.sendDestinationKeyboard(chatId: msg.chat.id, text: "Saved Reel (\(queue.count)/\(selectedBatchSize)). Where should this go?")
                        if queue.count >= selectedBatchSize {
                            flushNow = true
                        }
                    }
                }
            }

            if flushNow && !queue.isEmpty {
                await processBatchQueue(poller: poller)
            }
        } catch {
            log("Telegram sync error: \(error.localizedDescription)")
        }
    }

    func processBatchQueue(poller: TelegramPoller? = nil) async {
        let items = queue
        queue.removeAll()
        let processor = ReelMediaProcessor()

        for (index, item) in items.enumerated() {
            if index > 0 {
                log("Anti-rate-limit pause (8–16s)...")
                await processor.paceBetweenRequests()
            }
            log("Processing [\(index + 1)/\(items.count)] \(item.url.lastPathComponent)...")
            do {
                let media = try await processor.downloadAndExtract(from: item.url)
                defer { processor.cleanupTempFile(at: media.tempVideoURL) }

                let note = await inference.analyze(media: media, sourceURL: item.url, destination: item.destination)
                try writer.write(note: note)
                log("Saved to \(note.chapterFolder) & deleted temp video.")
            } catch {
                log("Failed \(item.url.absoluteString): \(error.localizedDescription)")
            }
        }
        await inference.unloadModel()
    }

    func compileCreator(handle: String, notifyChatId: Int64? = nil, poller: TelegramPoller? = nil) async {
        let crawler = ProfileReelsCrawler()
        let processor = ReelMediaProcessor()
        log("Crawling public Reels for \(handle)...")

        do {
            let urls = try await crawler.fetchRecentReelURLs(for: handle)
            log("Found \(urls.count) Reels for \(handle).")
            for (index, url) in urls.enumerated() {
                if index > 0 {
                    log("Anti-rate-limit pause (8–16s)...")
                    await processor.paceBetweenRequests()
                }
                let media = try await processor.downloadAndExtract(from: url)
                defer { processor.cleanupTempFile(at: media.tempVideoURL) }

                let note = await inference.analyze(media: media, sourceURL: url, destination: .personB, forcedCreator: handle)
                try writer.write(note: note)
            }
            await inference.unloadModel()
            log("Completed Creator Compilation for \(handle).")
            if let chatId = notifyChatId, let poller {
                await poller.sendMessage(chatId: chatId, text: "Finished compiling \(urls.count) Reels into Creators/\(handle).md")
            }
        } catch {
            log("Creator crawl failed: \(error.localizedDescription)")
        }
    }

    private func extractFirstURL(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.firstMatch(in: text, range: range)?.url
    }
}

struct SyncTelegramReelsIntent: AppIntent {
    static var title: LocalizedStringResource = "Sync Telegram Reels to Obsidian"
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        await ReelTextbookApp.sharedViewModel.syncTelegramNow()
        return .result()
    }
}

@main
struct ReelTextbookApp: App {
    @MainActor static let sharedViewModel = PipelineViewModel()
    @StateObject private var vm = ReelTextbookApp.sharedViewModel

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Form {
                    Section("1. Telegram Bot Token") {
                        SecureField("Paste @BotFather Token", text: $vm.botToken)
                    }

                    Section("2. Obsidian Vault Folder") {
                        HStack {
                            Text("Linked Folder")
                            Spacer()
                            Text(vm.linkedVaultName)
                                .foregroundStyle(.secondary)
                        }
                        Button("Link Obsidian Vault Folder") {
                            vm.showFolderPicker = true
                        }
                    }

                    Section("3. Sync & Batch Queue (\(vm.queue.count) queued)") {
                        Button(vm.isProcessing ? "Syncing..." : "Sync Telegram Reels Now") {
                            Task { await vm.syncTelegramNow() }
                        }
                        .disabled(vm.isProcessing)

                        if !vm.queue.isEmpty {
                            Button("Flush & Process Queue Now") {
                                Task { await vm.processBatchQueue() }
                            }
                        }
                    }

                    Section("4. Compile Full Creator Textbook") {
                        TextField("@username", text: $vm.creatorHandleInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Fetch & Compile All Reels") {
                            let handle = vm.creatorHandleInput
                            Task { await vm.compileCreator(handle: handle) }
                        }
                        .disabled(vm.isProcessing || vm.creatorHandleInput.isEmpty)
                    }

                    Section("Activity Log") {
                        ForEach(vm.statusLog, id: \.self) { entry in
                            Text(entry)
                                .font(.caption)
                                .monospaced()
                        }
                    }
                }
                .navigationTitle("ReelTextbook")
                .fileImporter(
                    isPresented: $vm.showFolderPicker,
                    allowedContentTypes: [.folder],
                    allowsMultipleSelection: false
                ) { result in
                    vm.handleFolderSelection(result)
                }
            }
        }
    }
}
