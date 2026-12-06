import SwiftUI
import UIKit
import BackgroundTasks
import AppIntents
import UniformTypeIdentifiers

final class AppDelegate: NSObject, UIApplicationDelegate {
    static let bgTaskIdentifier = "com.reeltextbook.batchcompile"

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.bgTaskIdentifier, using: nil) { task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in
                await ReelTextbookApp.sharedViewModel.handleBackgroundProcessingTask(processingTask)
            }
        }
        _ = BackgroundDownloadManager.shared
        return true
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        BackgroundDownloadManager.shared.systemCompletionHandler = completionHandler
    }
}

@MainActor
final class PipelineViewModel: ObservableObject {
    @AppStorage("tg_bot_token") var botToken: String = ""
    @AppStorage("tg_active_chat_id") var activeChatId: Int = 0

    @Published var linkedVaultName: String = "Not Linked"
    @Published var creatorHandleInput: String = ""
    @Published var statusLog: [String] = ["Ready (Hybrid Share Sheet + BGProcessing Mode)."]
    @Published var isListening: Bool = false
    @Published var isProcessing: Bool = false
    @Published var showFolderPicker: Bool = false
    @Published var queue: [QueuedReelItem] = []

    private let defaults = UserDefaults.standard
    private let queueKey = "tg_persisted_queue_items"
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
        let encoded = queue.map { "\($0.destination.rawValue)|||\($0.url.absoluteString)" }
        defaults.set(encoded, forKey: queueKey)
    }

    private func restoreQueue() {
        let encoded = defaults.stringArray(forKey: queueKey) ?? []
        queue = encoded.compactMap { entry in
            let parts = entry.components(separatedBy: "|||")
            guard parts.count == 2, let url = URL(string: parts[1]) else { return nil }
            let dest = DestinationTarget(rawValue: parts[0]) ?? .autoDetect
            return QueuedReelItem(url: url, destination: dest)
        }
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

    // MARK: - Path 1: Invisible Share Sheet / URL Handler

    func handleIncomingURL(_ incoming: URL) async {
        guard incoming.scheme?.lowercased() == "reeltextbook" else { return }
        let components = URLComponents(url: incoming, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []

        guard let rawURL = queryItems.first(where: { $0.name == "url" })?.value,
              let reelURL = extractFirstURL(in: rawURL) else {
            log("Share Sheet link missing valid Reel URL.")
            return
        }

        let destRaw = queryItems.first(where: { $0.name == "dest" })?.value ?? "Auto-Detect"
        let target = DestinationTarget(rawValue: destRaw) ?? .autoDetect

        if !queue.contains(where: { $0.url == reelURL }) {
            queue.append(QueuedReelItem(url: reelURL, destination: target))
            saveQueue()
        }
        log("Share Sheet received Reel → \(destRaw). Starting background pipeline...")
        await processBatchQueue(destinationLabel: destRaw)
    }

    // MARK: - Path 2: BGProcessingTask (Overnight / Charging Telegram Drain)

    func scheduleBackgroundProcessing() {
        let request = BGProcessingTaskRequest(identifier: AppDelegate.bgTaskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func handleBackgroundProcessingTask(_ task: BGProcessingTask) async {
        scheduleBackgroundProcessing()

        let worker = Task { @MainActor in
            await startAutoListener(singleBurst: true)
            if !queue.isEmpty {
                await processBatchQueue(destinationLabel: "Auto-Detect")
            }
        }

        task.expirationHandler = {
            worker.cancel()
        }

        await worker.value
        task.setTaskCompleted(success: true)
    }

    // MARK: - Live Telegram Poller

    func startAutoListener(singleBurst: Bool = false) async {
        guard !botToken.isEmpty, !isListening else { return }
        isListening = true
        defer { isListening = false }

        var bgTask: UIBackgroundTaskIdentifier = .invalid
        if singleBurst {
            bgTask = UIApplication.shared.beginBackgroundTask(withName: "TelegramSync") {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
        }
        defer {
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
        }

        let poller = TelegramPoller(token: botToken)
        let deadline = Date().addingTimeInterval(20)

        while !Task.isCancelled {
            if singleBurst && Date() >= deadline { break }
            if botToken.isEmpty { break }

            do {
                let updates = try await poller.fetchUpdates(timeout: 2)
                for update in updates {
                    await handleUpdate(update, poller: poller)
                }
            } catch is CancellationError {
                break
            } catch {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func handleUpdate(_ update: TGUpdate, poller: TelegramPoller) async {
        if let cb = update.callbackQuery, let data = cb.data, let chatId = cb.message?.chat.id {
            await poller.answerCallback(id: cb.id)
            activeChatId = Int(chatId)

            if data.hasPrefix("run:") {
                let chosen = String(data.dropFirst(4))
                let target = DestinationTarget(rawValue: chosen) ?? .autoDetect

                if queue.isEmpty {
                    await poller.sendMessage(chatId: chatId, text: "Queue already processed (check Obsidian).")
                    return
                }

                for idx in queue.indices {
                    queue[idx].destination = target
                }
                saveQueue()
                await poller.sendMessage(chatId: chatId, text: "Processing \(queue.count) Reel(s) → \(chosen)...")
                await processBatchQueue(destinationLabel: chosen, poller: poller)
            } else if data == "queue:hold" {
                scheduleBackgroundProcessing()
                await poller.sendMessage(chatId: chatId, text: "Holding \(queue.count) Reel(s). Will auto-compile when charging or on /run.")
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
                    await poller.sendMessage(chatId: msg.chat.id, text: "Processing \(queue.count) Reel(s)...")
                    await processBatchQueue(destinationLabel: "Auto-Detect", poller: poller)
                }
            } else if trimmed.hasPrefix("@") {
                await compileCreator(handle: trimmed, notifyChatId: msg.chat.id, poller: poller)
            } else if let url = extractFirstURL(in: trimmed) {
                if !queue.contains(where: { $0.url == url }) {
                    queue.append(QueuedReelItem(url: url, destination: .autoDetect))
                    saveQueue()
                    scheduleBackgroundProcessing()
                }
                log("Queued Reel (\(queue.count))")
                await poller.sendQuickActionKeyboard(
                    chatId: msg.chat.id,
                    text: "Queued (\(queue.count)). Tap where to save & run:"
                )
            }
        }
    }

    func processBatchQueue(destinationLabel: String = "Auto-Detect", poller: TelegramPoller? = nil) async {
        guard !isProcessing, !queue.isEmpty else { return }
        isProcessing = true

        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "ReelBatchProcess") {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }
        defer {
            isProcessing = false
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
        }

        let items = queue
        queue.removeAll()
        saveQueue()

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
                text: "Done! Saved \(savedCount)/\(items.count) Reel(s) to \(destinationLabel) in Obsidian."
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

struct SaveReelIntent: AppIntent {
    static var title: LocalizedStringResource = "Save Reel to Obsidian"
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Reel URL")
    var reelURL: String

    @Parameter(title: "Destination", default: "Auto-Detect")
    var destination: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        var components = URLComponents(string: "reeltextbook://save")!
        components.queryItems = [
            URLQueryItem(name: "url", value: reelURL),
            URLQueryItem(name: "dest", value: destination)
        ]
        if let url = components.url {
            await ReelTextbookApp.sharedViewModel.handleIncomingURL(url)
        }
        return .result(dialog: "Saved Reel to \(destination) in Obsidian.")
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
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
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
                            Text(vm.isProcessing ? "Processing Reels..." : (vm.isListening ? "Auto-Listening + BG Scheduled" : "Waiting for Bot Token"))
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
                .onOpenURL { url in
                    Task { await vm.handleIncomingURL(url) }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .background {
                        vm.scheduleBackgroundProcessing()
                    }
                }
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
