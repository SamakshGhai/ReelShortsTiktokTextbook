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
    @Published var statusLog: [String] = ["Ready (Interchangeable Vision Model Mode)."]
    @Published var isListening: Bool = false
    @Published var isProcessing: Bool = false
    @Published var showFolderPicker: Bool = false
    @Published var showSavedBrowserSheet: Bool = false
    @Published var showCreatorBrowserSheet: Bool = false

    @Published var selectedModel: LocalModelOption = SmolVLM2Engine.shared.selectedModel {
        didSet {
            SmolVLM2Engine.shared.selectedModel = selectedModel
            if selectedModel == .smolVLM2_2_2B {
                showSavedBrowserSheet = false
                showCreatorBrowserSheet = false
            }
            Task { await refreshModelStatus() }
        }
    }
    @Published var smolVLMReady: Bool = false
    @Published var isDownloadingModel: Bool = false
    @Published var queue: [QueuedReelItem] = []

    private let defaults = UserDefaults.standard
    private let queueKey = "tg_persisted_queue_items"
    private var customDestinations: [String: String] = [:]
    private let writer = ObsidianVaultWriter()
    private let inference = SequentialInferenceEngine()

    init() {
        if let url = writer.resolveVaultURL() {
            linkedVaultName = url.lastPathComponent
        }
        restoreQueue()
        Task {
            await refreshModelStatus()
        }
    }

    func refreshModelStatus() async {
        smolVLMReady = await SmolVLM2Engine.shared.isModelReady(selectedModel)
    }

    func log(_ message: String) {
        statusLog.insert("[\(Date().formatted(date: .omitted, time: .shortened))] \(message)", at: 0)
    }

    func downloadSelectedModel() async {
        guard !isDownloadingModel else { return }
        isDownloadingModel = true
        defer { isDownloadingModel = false }

        let target = selectedModel
        do {
            try await SmolVLM2Engine.shared.downloadWeights(for: target) { [weak self] msg in
                Task { @MainActor in
                    self?.log(msg)
                }
            }
            await refreshModelStatus()
        } catch {
            log("Model download failed: \(error.localizedDescription)")
        }
    }

    func deleteSelectedModelWeights() async {
        SmolVLM2Engine.shared.deleteDownloadedWeights(for: selectedModel)
        await refreshModelStatus()
        log("Deleted cached weights for \(selectedModel.displayName).")
    }

    private func saveQueue() {
        let encoded = queue.map { item -> String in
            let dest = customDestinations[item.url.absoluteString] ?? item.destination.rawValue
            return "\(dest)|||\(item.url.absoluteString)"
        }
        defaults.set(encoded, forKey: queueKey)
    }

    private func restoreQueue() {
        let encoded = defaults.stringArray(forKey: queueKey) ?? []
        queue = encoded.compactMap { entry in
            let parts = entry.components(separatedBy: "|||")
            guard parts.count == 2, let url = URL(string: parts[1]) else { return nil }
            customDestinations[url.absoluteString] = parts[0]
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
                log("Linked textbook folder: \(url.lastPathComponent)")
            } catch {
                log("Bookmark error: \(error.localizedDescription)")
            }
        case .failure(let error):
            log("Folder picker error: \(error.localizedDescription)")
        }
    }

    // MARK: - Path 1: Share Sheet / Shortcut URL Handler

    func handleIncomingURL(_ incoming: URL) async {
        guard incoming.scheme?.lowercased() == "reeltextbook" else { return }
        let components = URLComponents(url: incoming, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []

        guard let rawURL = queryItems.first(where: { $0.name == "url" })?.value,
              let reelURL = extractFirstURL(in: rawURL) else {
            log("Share Sheet link missing valid Reel URL.")
            return
        }

        let rawDest = queryItems.first(where: { $0.name == "dest" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let destLabel = rawDest.isEmpty ? "Auto-Detect" : rawDest
        let target = DestinationTarget(rawValue: destLabel) ?? .autoDetect

        customDestinations[reelURL.absoluteString] = destLabel
        if !queue.contains(where: { $0.url == reelURL }) {
            queue.append(QueuedReelItem(url: reelURL, destination: target))
            saveQueue()
        }

        log("Received Reel → '\(destLabel)'. Running \(selectedModel.displayName)...")
        await processBatchQueue(destinationLabel: destLabel)
    }

    // MARK: - Path 2: BGProcessingTask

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
        task.expirationHandler = { worker.cancel() }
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
            if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask) }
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
                    await poller.sendMessage(chatId: chatId, text: "Queue already processed (check textbook folder).")
                    return
                }
                for idx in queue.indices {
                    queue[idx].destination = target
                    customDestinations[queue[idx].url.absoluteString] = chosen
                }
                saveQueue()
                await poller.sendMessage(chatId: chatId, text: "Processing \(queue.count) Reel(s) → \(chosen)...")
                await processBatchQueue(destinationLabel: chosen, poller: poller)
            } else if data == "queue:hold" {
                scheduleBackgroundProcessing()
                await poller.sendMessage(chatId: chatId, text: "Holding \(queue.count) Reel(s).")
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
                creatorHandleInput = trimmed
                await poller.sendMessage(
                    chatId: msg.chat.id,
                    text: "Prefilled \(trimmed). Select SmolVLM2-500M in ReelTextbook → Creator Reels Browser to scroll & compile safely."
                )
            } else if let url = extractFirstURL(in: trimmed) {
                customDestinations[url.absoluteString] = "Auto-Detect"
                if !queue.contains(where: { $0.url == url }) {
                    queue.append(QueuedReelItem(url: url, destination: .autoDetect))
                    saveQueue()
                }
                scheduleBackgroundProcessing()
                log("Queued Reel (\(queue.count))")
                await poller.sendQuickActionKeyboard(chatId: msg.chat.id, text: "Queued (\(queue.count)). Tap where to save & run:")
            }
        }
    }

    func processBatchQueue(destinationLabel: String = "Auto-Detect", poller: TelegramPoller? = nil) async {
        guard !isProcessing, !queue.isEmpty else { return }
        isProcessing = true
        UIApplication.shared.isIdleTimerDisabled = true

        var bgTask: UIBackgroundTaskIdentifier = .invalid
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "ReelBatchProcess") {
            UIApplication.shared.endBackgroundTask(bgTask)
            bgTask = .invalid
        }

        defer {
            isProcessing = false
            UIApplication.shared.isIdleTimerDisabled = false
            if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask) }
        }

        let items = queue
        queue.removeAll()
        saveQueue()

        let processor = ReelMediaProcessor()
        var savedCount = 0

        for (index, item) in items.enumerated() {
            if index > 0 {
                log("Anti-rate-limit pause (8-16s)...")
                await processor.paceBetweenRequests()
            }

            let itemDest = customDestinations.removeValue(forKey: item.url.absoluteString) ?? destinationLabel
            log("Processing [\(index + 1)/\(items.count)] \(item.url.lastPathComponent) → \(itemDest)...")
            do {
                let media = try await processor.downloadAndExtract(
                    from: item.url,
                    taxonomyDestination: itemDest
                )
                defer { processor.cleanupTempFile(at: media.tempVideoURL) }

                let note = await inference.analyze(media: media, sourceURL: item.url, destination: item.destination)
                let savedPath = try writer.write(
                    note: note,
                    destinationOverride: itemDest,
                    visualNotesOverride: media.visualDescription,
                    accountOverride: media.creatorHandle
                )
                savedCount += 1
                log("Saved → \(savedPath)")
            } catch {
                log("Failed \(item.url.absoluteString): \(error.localizedDescription)")
            }
        }

        await inference.unloadModel()

        let activePoller = poller ?? (botToken.isEmpty ? nil : TelegramPoller(token: botToken))
        if let activePoller, activeChatId != 0 {
            await activePoller.sendMessage(
                chatId: Int64(activeChatId),
                text: "Done! Saved \(savedCount)/\(items.count) Reel(s) to \(destinationLabel)."
            )
        }
    }

    // MARK: - Authenticated Saved Reels Sync

    func syncAuthenticatedSavedReels(urls: [URL], cookieHeader: String, destination: String) async -> [String] {
        guard !urls.isEmpty else { return [] }
        isProcessing = true
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            isProcessing = false
            UIApplication.shared.isIdleTimerDisabled = false
        }

        let processor = ReelMediaProcessor()
        var savedShortcodes: [String] = []

        for (index, url) in urls.enumerated() {
            if index > 0 {
                log("Anti-rate-limit pause (8-16s)...")
                await processor.paceBetweenRequests()
            }
            log("Saved Sync [\(index + 1)/\(urls.count)] \(url.lastPathComponent)...")
            do {
                let media = try await processor.downloadAndExtract(
                    from: url,
                    cookieHeader: cookieHeader,
                    taxonomyDestination: destination
                )
                defer { processor.cleanupTempFile(at: media.tempVideoURL) }

                let note = await inference.analyze(media: media, sourceURL: url, destination: .autoDetect)
                let savedPath = try writer.write(
                    note: note,
                    destinationOverride: destination,
                    visualNotesOverride: media.visualDescription,
                    accountOverride: media.creatorHandle
                )
                let code = url.pathComponents.last(where: { $0 != "/" && $0 != "reel" && $0 != "p" }) ?? url.lastPathComponent
                savedShortcodes.append(code)
                log("Saved → \(savedPath)")
            } catch {
                log("Skipped \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        await inference.unloadModel()
        return savedShortcodes
    }

    // MARK: - Authenticated Creator Textbook Sync

    @discardableResult
    func compileAuthenticatedCreatorReels(urls: [URL], handle: String, cookieHeader: String) async -> Int {
        let normalizedHandle = ProfileReelsCrawler.normalizeHandle(handle)
        guard !normalizedHandle.isEmpty, !urls.isEmpty else { return 0 }
        let atHandle = "@\(normalizedHandle)"

        isProcessing = true
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            isProcessing = false
            UIApplication.shared.isIdleTimerDisabled = false
        }

        let processor = ReelMediaProcessor()
        var savedCount = 0

        for (index, url) in urls.enumerated() {
            if index > 0 {
                log("Anti-rate-limit pause (8-16s)...")
                await processor.paceBetweenRequests()
            }
            log("Creator Sync [\(index + 1)/\(urls.count)] \(url.lastPathComponent) → Reel-Textbook-\(normalizedHandle)...")
            do {
                let media = try await processor.downloadAndExtract(
                    from: url,
                    cookieHeader: cookieHeader,
                    prefetchedAuthor: normalizedHandle,
                    taxonomyDestination: atHandle
                )
                defer { processor.cleanupTempFile(at: media.tempVideoURL) }

                let note = await inference.analyze(
                    media: media,
                    sourceURL: url,
                    destination: .personB,
                    forcedCreator: atHandle
                )
                let savedPath = try writer.write(
                    note: note,
                    destinationOverride: atHandle,
                    visualNotesOverride: media.visualDescription,
                    accountOverride: atHandle
                )
                savedCount += 1
                log("Saved → \(savedPath)")
            } catch {
                log("Skipped \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        await inference.unloadModel()
        log("Completed Creator Textbook: Reel-Textbook-\(normalizedHandle) (\(savedCount)/\(urls.count) saved)")
        return savedCount
    }

    private func extractFirstURL(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.firstMatch(in: text, range: range)?.url
    }
}

struct SaveReelIntent: AppIntent {
    static var title: LocalizedStringResource = "Save Reel to Textbook Folder"
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Reel URL")
    var reelURL: String

    @Parameter(title: "Textbook Name (blank = Auto-Detect, or type 'test')", default: "Auto-Detect")
    var destination: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let chosen = destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Auto-Detect" : destination
        var components = URLComponents(string: "reeltextbook://save")!
        components.queryItems = [
            URLQueryItem(name: "url", value: reelURL),
            URLQueryItem(name: "dest", value: chosen)
        ]
        if let url = components.url {
            await ReelTextbookApp.sharedViewModel.handleIncomingURL(url)
        }
        return .result(dialog: "Saved Reel to \(chosen).")
    }
}

struct SyncTelegramReelsIntent: AppIntent {
    static var title: LocalizedStringResource = "Sync Telegram Reels"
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
                    Section("1. Textbook Folder (or Obsidian Vault)") {
                        HStack {
                            Text("Linked Folder")
                            Spacer()
                            Text(vm.linkedVaultName)
                                .foregroundStyle(.secondary)
                        }
                        Button("Choose Textbook / Vault Folder") {
                            vm.showFolderPicker = true
                        }
                    }

                    Section("2. Local On-Device Model (Metal)") {
                        Picker("Active Model", selection: $vm.selectedModel) {
                            ForEach(LocalModelOption.allCases) { option in
                                Text(option.displayName).tag(option)
                            }
                        }
                        .disabled(vm.isDownloadingModel || vm.isProcessing)

                        HStack {
                            Circle()
                                .fill(vm.smolVLMReady ? Color.green : Color.orange)
                                .frame(width: 10, height: 10)
                            Text(vm.smolVLMReady ? "Weights Ready (On-Device Metal)" : "Weights Not Downloaded")
                        }
                        .foregroundStyle(.secondary)

                        if !vm.smolVLMReady {
                            Button(vm.isDownloadingModel ? "Downloading GGUF Weights..." : "Download Selected Model") {
                                Task { await vm.downloadSelectedModel() }
                            }
                            .disabled(vm.isDownloadingModel)
                        } else {
                            Button("Delete Cached Model Weights", role: .destructive) {
                                Task { await vm.deleteSelectedModelWeights() }
                            }
                            .disabled(vm.isDownloadingModel || vm.isProcessing)
                        }
                    }

                    if vm.selectedModel == .smolVLM2_500M {
                        Section("3. Sync & Unsave My Saved Reels") {
                            Button("Open Instagram Saved Reels Grid") {
                                vm.showSavedBrowserSheet = true
                            }
                            .disabled(vm.isProcessing)
                        }

                        Section("4. Compile Creator Textbook (Authenticated Browser)") {
                            TextField("Enter creator username (e.g. @username)", text: $vm.creatorHandleInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("Open Creator Reels Browser") {
                                vm.showCreatorBrowserSheet = true
                            }
                            .disabled(vm.isProcessing)
                        }
                    } else {
                        Section("Batch Saved Sync & Creator Textbook") {
                            Label {
                                Text("Run the 2.2B model on your computer if you want the same 2.2B quality while batch-saving videos to a textbook and unsaving them. Switch to SmolVLM2-500M above to use those features directly on iPhone.")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            } icon: {
                                Image(systemName: "desktopcomputer")
                                    .foregroundStyle(.blue)
                            }
                        }
                    }

                    Section("5. Live Queue & Optional Telegram Bot") {
                        SecureField("Optional @BotFather Token", text: $vm.botToken)
                        HStack {
                            Circle()
                                .fill(vm.isListening ? Color.green : Color.orange)
                                .frame(width: 10, height: 10)
                            Text(vm.isProcessing ? "Processing Reels..." : "\(vm.queue.count) queued")
                        }
                        .foregroundStyle(.secondary)

                        if !vm.queue.isEmpty {
                            Button("Process Queue Now (\(vm.queue.count))") {
                                Task { await vm.processBatchQueue() }
                            }
                            .disabled(vm.isProcessing)
                        }
                    }

                    Section("Activity Log") {
                        ForEach(vm.statusLog, id: \.self) { entry in
                            Text(entry)
                        }
                    }
                    .font(.caption)
                    .monospaced()
                }
                .navigationTitle("ReelTextbook")
                .onOpenURL { url in
                    Task { await vm.handleIncomingURL(url) }
                }
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active {
                        Task { await vm.refreshModelStatus() }
                    } else if newPhase == .background {
                        vm.scheduleBackgroundProcessing()
                    }
                }
                .task(id: "\(vm.botToken)-\(scenePhase == .active)") {
                    if scenePhase == .active, !vm.botToken.isEmpty {
                        await vm.startAutoListener(singleBurst: false)
                    }
                }
                .sheet(isPresented: $vm.showSavedBrowserSheet) {
                    SavedReelsSyncSheet(vm: vm)
                }
                .sheet(isPresented: $vm.showCreatorBrowserSheet) {
                    CreatorReelsSyncSheet(vm: vm, creatorHandle: vm.creatorHandleInput)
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
