import SwiftUI
import AppIntents
import UniformTypeIdentifiers

@MainActor
final class PipelineViewModel: ObservableObject {
    @AppStorage("tg_bot_token") var botToken: String = ""
    @AppStorage("tg_active_destination") var activeDestinationRaw: String = ""
    @AppStorage("tg_batch_target") var batchTarget: Int = 0
    @AppStorage("tg_active_chat_id") var activeChatId: Int = 0

    @Published var linkedVaultName: String = "Not Linked"
    @Published var creatorHandleInput: String = ""
    @Published var statusLog: [String] = ["Ready (Auto-Listening Mode)."]
    @Published var isListening: Bool = false
    @Published var isProcessing: Bool = false
    @Published var showFolderPicker: Bool = false
    @Published var queue: [QueuedReelItem] = []

    private let defaults = UserDefaults.standard
    private let queueKey = "tg_persisted_queue_urls"
    private let writer = ObsidianVaultWriter()
    private let inference = SequentialInferenceEngine()

    init() {
        if let url = writer.resolveVaultURL() {
            linkedVaultName = url.lastPathComponent
        }
        restoreQueue()
    }

    func log(_ message: String) {
        statusLog.insert("[\(Date().formatted(date: .omitted, time: .shortened))] \(message)", at: 0)
    }

    private func saveQueue() {
        let strings = queue.map(\.url.absoluteString)
        defaults.set(strings, forKey: queueKey)
    }

    private func restoreQueue() {
        let strings = defaults.stringArray(forKey: queueKey) ?? []
        let dest = DestinationTarget(rawValue: activeDestinationRaw) ?? .autoDetect
        queue = strings.compactMap { URL(string: $0) }.map { QueuedReelItem(url: $0, destination: dest) }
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

    /// Continuous live listener while app is open (and 25s burst when triggered by Shortcuts).
    func startAutoListener(singleBurst: Bool = false) async {
        guard !botToken.isEmpty else { return }
        guard !isListening else { return }
        isListening = true
        defer { isListening = false }

        let poller = TelegramPoller(token: botToken)
        let burstDeadline = Date().addingTimeInterval(25)

        while !Task.isCancelled {
            if singleBurst && Date() >= burstDeadline { break }
            if botToken.isEmpty { break }

            do {
                let updates = try await poller.fetchUpdates(timeout: 8)
                for update in updates {
                    await handleUpdate(update, poller: poller)
                }

                // Trigger processing once destination + batch size are set and queue meets target
                if !activeDestinationRaw.isEmpty, batchTarget > 0, queue.count >= batchTarget, !isProcessing {
                    await processBatchQueue(poller: poller)
                    if singleBurst { break }
                }
            } catch is CancellationError {
                break
            } catch {
                log("Telegram poll error: \(error.localizedDescription)")
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func handleUpdate(_ update: TGUpdate, poller: TelegramPoller) async {
        if let cb = update.callbackQuery, let data = cb.data, let chatId = cb.message?.chat.id {
            await poller.answerCallback(id: cb.id)
            activeChatId = Int(chatId)

            if data.hasPrefix("dest:") {
                let chosen = String(data.dropFirst(5))
                activeDestinationRaw = chosen
                let target = DestinationTarget(rawValue: chosen) ?? .autoDetect
                for idx in queue.indices {
                    queue[idx].destination = target
                }
                log("Destination set: \(chosen)")
                await poller.sendBatchKeyboard(
                    chatId: chatId,
                    text: "Destination: \(chosen) (\(queue.count) queued). Choose batch size:"
                )
            } else if data.hasPrefix("batch:") {
                let count = Int(data.dropFirst(6)) ?? 1
                batchTarget = count
                log("Batch size set: \(count) (queued \(queue.count)/\(count))")
                if queue.count < count {
                    await poller.sendMessage(
                        chatId: chatId,
                        text: "Waiting for \(count) Reels (currently \(queue.count)/\(count)). Send more or /run anytime."
                    )
                }
            }
            return
        }

        if let msg = update.message, let text = msg.text {
            activeChatId = Int(msg.chat.id)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

            if trimmed == "/start" {
                await poller.sendMessage(chatId: msg.chat.id, text: "ReelTextbook connected. Forward any Instagram Reel.")
            } else if trimmed == "/run" {
                if !queue.isEmpty {
                    if activeDestinationRaw.isEmpty { activeDestinationRaw = DestinationTarget.autoDetect.rawValue }
                    batchTarget = queue.count
                }
            } else if trimmed.hasPrefix("@") {
                await compileCreator(handle: trimmed, notifyChatId: msg.chat.id, poller: poller)
            } else if let url = extractFirstURL(in: trimmed) {
                if !queue.contains(where: { $0.url == url }) {
                    let dest = DestinationTarget(rawValue: activeDestinationRaw) ?? .autoDetect
                    queue.append(QueuedReelItem(url: url, destination: dest))
                    saveQueue()
                }
                log("Queued Reel (\(queue.count))")

                if activeDestinationRaw.isEmpty {
                    await poller.sendDestinationKeyboard(
                        chatId: msg.chat.id,
                        text: "Saved Reel (\(queue.count)). Where should this go?"
                    )
                } else if batchTarget == 0 {
                    await poller.sendBatchKeyboard(
                        chatId: msg.chat.id,
                        text: "Saved Reel (\(queue.count)). Destination: \(activeDestinationRaw). Choose batch size:"
                    )
                } else if queue.count < batchTarget {
                    await poller.sendMessage(
                        chatId: msg.chat.id,
                        text: "Queued \(queue.count)/\(batchTarget)."
                    )
                }
            }
        }
    }

    func processBatchQueue(poller: TelegramPoller? = nil) async {
        guard !isProcessing, !queue.isEmpty else { return }
        isProcessing = true
        defer { isProcessing = false }

        let countToTake = batchTarget > 0 ? min(batchTarget, queue.count) : queue.count
        let items = Array(queue.prefix(countToTake))
        queue.removeFirst(countToTake)
        saveQueue()

        let finishedDest = activeDestinationRaw.isEmpty ? "Auto-Detect" : activeDestinationRaw
        activeDestinationRaw = ""
        batchTarget = 0

        let processor = ReelMediaProcessor()
        var savedCount = 0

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
                savedCount += 1
                log("Saved to \(note.chapterFolder) & deleted temp video.")
            } catch {
                log("Failed \(item.url.absoluteString): \(error.localizedDescription)")
            }
        }
        await inference.unloadModel()

        let activePoller = poller ?? (botToken.isEmpty ? nil : TelegramPoller(token: botToken))
        if let activePoller, activeChatId != 0 {
            await activePoller.sendMessage(
                chatId: Int64(activeChatId),
                text: "Done! Saved \(savedCount)/\(items.count) Reel(s) to \(finishedDest) in Obsidian."
            )
        }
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
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await ReelTextbookApp.sharedViewModel.startAutoListener(singleBurst: true)
        return .result()
    }
}

@main
struct ReelTextbookApp: App {
    @MainActor static let sharedViewModel = PipelineViewModel()
    @StateObject private var vm = ReelTextbookApp.sharedViewModel
    @Environment(\.scenePhase) private var scenePhase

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

                    Section("3. Live Queue (\(vm.queue.count) queued)") {
                        HStack {
                            Circle()
                                .fill(vm.isListening ? Color.green : Color.orange)
                                .frame(width: 10, height: 10)
                            Text(vm.isProcessing ? "Processing Reels..." : (vm.isListening ? "Auto-Listening to Telegram..." : "Waiting for Bot Token"))
                                .foregroundStyle(.secondary)
                        }

                        if !vm.queue.isEmpty {
                            Button("Process Queue Now (\(vm.queue.count))") {
                                Task { await vm.processBatchQueue() }
                            }
                            .disabled(vm.isProcessing)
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
                .task(id: "\(vm.botToken)-\(scenePhase == .active)") {
                    if scenePhase == .active, !vm.botToken.isEmpty {
                        await vm.startAutoListener(singleBurst: false)
                    }
                }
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
