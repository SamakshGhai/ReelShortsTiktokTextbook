import SwiftUI
import WebKit

@MainActor
final class SavedReelsBrowserController: ObservableObject {
    let webView: WKWebView
    @Published var statusText: String = "Log in if needed, then scroll to load posts."
    @Published var isRunning: Bool = false

    init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        self.webView = WKWebView(frame: .zero, configuration: config)
        self.webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1"
    }

    func loadSavedGrid(username: String) {
        let clean = Self.cleanHandle(username)
        let target = clean.isEmpty
            ? "https://www.instagram.com/"
            : "https://www.instagram.com/\(clean)/saved/all-posts/"
        if let url = URL(string: target) {
            webView.load(URLRequest(url: url))
        }
    }

    func loadCreatorReelsGrid(username: String) {
        let clean = Self.cleanHandle(username)
        let target = clean.isEmpty
            ? "https://www.instagram.com/"
            : "https://www.instagram.com/\(clean)/reels/"
        if let url = URL(string: target) {
            webView.load(URLRequest(url: url))
        }
    }

    func clearInstagramCookiesAndReloadLogin() async {
        let store = webView.configuration.websiteDataStore
        let cookies = await store.httpCookieStore.allCookies()
        for cookie in cookies where cookie.domain.contains("instagram.com") {
            await store.httpCookieStore.deleteCookie(cookie)
        }
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        for record in records where record.displayName.contains("instagram") {
            await store.removeData(ofTypes: record.dataTypes, for: [record])
        }
        statusText = "Cleared Instagram session. Log in with your desired account."
        if let url = URL(string: "https://www.instagram.com/accounts/login/") {
            webView.load(URLRequest(url: url))
        }
    }

    func currentCookieHeader() async -> String {
        let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
        return cookies
            .filter { $0.domain.contains("instagram.com") }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }

    func scrapeVisibleSavedURLs(limit: Int = 25) async -> [URL] {
        let js = """
        (() => {
            const links = Array.from(document.querySelectorAll('a[href*="/reel/"], a[href*="/reels/"], a[href*="/p/"]'));
            const seen = new Set();
            const out = [];
            for (const a of links) {
                const href = a.href.split('?')[0];
                if (!seen.has(href)) {
                    seen.add(href);
                    out.push(href);
                }
            }
            return out;
        })();
        """
        guard let rawList = try? await webView.evaluateJavaScript(js) as? [String] else { return [] }
        return rawList.prefix(limit).compactMap { URL(string: $0) }
    }

    func scrapeVisibleCreatorReelURLs(limit: Int = 15) async -> [URL] {
        let js = """
        (() => {
            const links = Array.from(document.querySelectorAll('a[href*="/reel/"], a[href*="/reels/"], a[href*="/p/"]'));
            const seen = new Set();
            const out = [];
            for (const a of links) {
                const href = a.href.split('?')[0];
                if (!seen.has(href)) {
                    seen.add(href);
                    out.push(href);
                }
            }
            return out;
        })();
        """
        guard let rawList = try? await webView.evaluateJavaScript(js) as? [String] else { return [] }
        return rawList.prefix(limit).compactMap { URL(string: $0) }
    }

    /// Pure browser CSS/DOM unsave:
    /// 1. Tries grid "Select" -> `a[href*="/${code}/"]` -> "Unsave" -> `[role="dialog"] button`
    /// 2. If "Select" isn't shown on mobile, opens each saved Reel and clicks `svg[aria-label="Remove"]`
    func bulkUnsaveOnGrid(savedShortcodes: [String], returnToUsername: String = "") async -> String {
        guard !savedShortcodes.isEmpty else { return "No saved shortcodes to unsave." }
        let codesJSON = (try? String(data: JSONEncoder().encode(savedShortcodes), encoding: .utf8)) ?? "[]"

        let clickSelectJS = """
        (() => {
            const candidates = Array.from(document.querySelectorAll('button, [role="button"], span, div'));
            const selBtn = candidates.find(el => (el.innerText || '').trim().toLowerCase() === 'select');
            if (!selBtn) return false;
            const clickable = selBtn.closest('button, [role="button"]') || selBtn;
            clickable.click();
            return true;
        })();
        """
        let clickedSelect = (try? await webView.evaluateJavaScript(clickSelectJS) as? Bool) ?? false

        if clickedSelect {
            try? await Task.sleep(nanoseconds: 1_200_000_000)

            let checkTilesJS = """
            (() => {
                const codes = \(codesJSON);
                let checked = 0;
                for (const code of codes) {
                    const link = document.querySelector(`a[href*="/${code}/"]`);
                    if (link) {
                        link.scrollIntoView({ block: 'center' });
                        link.click();
                        checked++;
                    }
                }
                return checked;
            })();
            """
            let checkedCount = (try? await webView.evaluateJavaScript(checkTilesJS) as? Int) ?? 0

            if checkedCount > 0 {
                try? await Task.sleep(nanoseconds: 1_200_000_000)

                let confirmUnsaveJS = """
                (() => {
                    const btns = Array.from(document.querySelectorAll('button, [role="button"]'));
                    const unsaveBar = btns.find(b => (b.innerText || '').trim().toLowerCase().startsWith('unsave'));
                    if (!unsaveBar) return 'no_bar';
                    unsaveBar.click();
                    setTimeout(() => {
                        const dialogBtns = Array.from(document.querySelectorAll('[role="dialog"] button, [role="dialog"] [role="button"]'));
                        const confirmBtn = dialogBtns.find(b => (b.innerText || '').trim().toLowerCase() === 'unsave');
                        if (confirmBtn) confirmBtn.click();
                    }, 600);
                    return 'triggered';
                })();
                """
                let result = (try? await webView.evaluateJavaScript(confirmUnsaveJS) as? String) ?? "failed"
                if result == "triggered" {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    return "Bulk Unsave completed on grid for \(checkedCount) post(s)."
                }
            }
        }

        // Mobile fallback: navigate to each saved post and click the bookmark icon CSS selector
        let clickBookmarkJS = """
        (() => {
            const removeIcon = document.querySelector('svg[aria-label="Remove"], svg[aria-label="Unsave"]');
            if (!removeIcon) return false;
            const clickable = removeIcon.closest('button, [role="button"]') || removeIcon.parentElement;
            if (!clickable) return false;
            clickable.click();
            return true;
        })();
        """

        var unsavedCount = 0
        for code in savedShortcodes {
            guard let postURL = URL(string: "https://www.instagram.com/reel/\(code)/") else { continue }
            webView.load(URLRequest(url: postURL))
            try? await Task.sleep(nanoseconds: 2_800_000_000)

            let clicked = (try? await webView.evaluateJavaScript(clickBookmarkJS) as? Bool) ?? false
            if clicked {
                unsavedCount += 1
                try? await Task.sleep(nanoseconds: 900_000_000)
            }
        }

        if !returnToUsername.isEmpty {
            loadSavedGrid(username: returnToUsername)
        }
        return "Unsaved \(unsavedCount)/\(savedShortcodes.count) post(s) via browser bookmark selector."
    }

    static func cleanHandle(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://www.instagram.com/", with: "")
            .replacingOccurrences(of: "https://instagram.com/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/@"))
    }
}

struct WebViewWrapper: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct SavedReelsSyncSheet: View {
    @ObservedObject var vm: PipelineViewModel
    @StateObject private var browser = SavedReelsBrowserController()
    @AppStorage("ig_own_username") private var ownUsername: String = ""
    @State private var textbookName: String = "Auto-Detect"
    @State private var autoUnsaveAfterSave: Bool = true
    @State private var batchLimit: Int = 15
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack {
                    TextField("Your IG username (no @)", text: $ownUsername)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    Button("Open Saved") {
                        browser.loadSavedGrid(username: ownUsername)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal)

                HStack {
                    TextField("Textbook (or 'test')", text: $textbookName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    Stepper("Max \(batchLimit)", value: $batchLimit, in: 1...30)
                        .fixedSize()
                    Toggle("Auto-Unsave", isOn: $autoUnsaveAfterSave)
                        .labelsHidden()
                    Text("Unsave")
                        .font(.caption)
                }
                .padding(.horizontal)

                Text(browser.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)

                WebViewWrapper(webView: browser.webView)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Button {
                    Task {
                        browser.isRunning = true
                        defer { browser.isRunning = false }
                        let urls = await browser.scrapeVisibleSavedURLs(limit: batchLimit)
                        let cookies = await browser.currentCookieHeader()
                        browser.statusText = "Found \(urls.count) posts. Processing & saving to Obsidian..."
                        let savedCodes = await vm.syncAuthenticatedSavedReels(
                            urls: urls,
                            cookieHeader: cookies,
                            destination: textbookName
                        )
                        if autoUnsaveAfterSave && !savedCodes.isEmpty {
                            browser.statusText = "Saved \(savedCodes.count) to Obsidian. Unsaving via browser..."
                            let unsaveMsg = await browser.bulkUnsaveOnGrid(
                                savedShortcodes: savedCodes,
                                returnToUsername: ownUsername
                            )
                            browser.statusText = unsaveMsg
                            vm.log(unsaveMsg)
                        } else {
                            browser.statusText = "Done! Saved \(savedCodes.count) Reel(s) to \(textbookName)."
                        }
                    }
                } label: {
                    Text(browser.isRunning ? "Syncing & Running SmolVLM2-2.2B..." : "Sync Visible Saved Reels to Obsidian")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(browser.isRunning)
                .padding()
            }
            .navigationTitle("Saved Reels Sync & Unsave")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Switch Account") {
                        Task { await browser.clearInstagramCookiesAndReloadLogin() }
                    }
                    .font(.caption)
                    .disabled(browser.isRunning)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                browser.loadSavedGrid(username: ownUsername)
            }
        }
    }
}

struct CreatorReelsSyncSheet: View {
    @ObservedObject var vm: PipelineViewModel
    @StateObject private var browser = SavedReelsBrowserController()
    @State var creatorHandle: String
    @State private var batchLimit: Int = 10
    @Environment(\.dismiss) private var dismiss

    private var cleanHandle: String {
        SavedReelsBrowserController.cleanHandle(creatorHandle)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack {
                    TextField("Creator username (e.g. @username)", text: $creatorHandle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    Button("Load Reels") {
                        vm.creatorHandleInput = creatorHandle
                        browser.loadCreatorReelsGrid(username: creatorHandle)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal)

                HStack {
                    Text("Target: Reel-Textbook-\(cleanHandle.isEmpty ? "creator" : cleanHandle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Stepper("Max \(batchLimit)", value: $batchLimit, in: 1...25)
                        .fixedSize()
                }
                .padding(.horizontal)

                Text(browser.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)

                WebViewWrapper(webView: browser.webView)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                Button {
                    Task {
                        let targetUser = cleanHandle
                        guard !targetUser.isEmpty else {
                            browser.statusText = "Enter a creator username first."
                            return
                        }
                        browser.isRunning = true
                        defer { browser.isRunning = false }

                        let urls = await browser.scrapeVisibleCreatorReelURLs(limit: batchLimit)
                        let cookies = await browser.currentCookieHeader()
                        guard !urls.isEmpty else {
                            browser.statusText = "No Reels visible yet—scroll down on the creator's Reels tab first."
                            return
                        }

                        browser.statusText = "Compiling \(urls.count) visible Reels into Reel-Textbook-\(targetUser)..."
                        let savedCount = await vm.compileAuthenticatedCreatorReels(
                            urls: urls,
                            handle: targetUser,
                            cookieHeader: cookies
                        )
                        browser.statusText = "Done! Saved \(savedCount)/\(urls.count) Reels to Reel-Textbook-\(targetUser)."
                    }
                } label: {
                    Text(browser.isRunning ? "Compiling & Running SmolVLM2-2.2B..." : "Compile Visible Creator Reels")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(browser.isRunning || cleanHandle.isEmpty)
                .padding()
            }
            .navigationTitle("Creator Textbook Browser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Switch Account") {
                        Task { await browser.clearInstagramCookiesAndReloadLogin() }
                    }
                    .font(.caption)
                    .disabled(browser.isRunning)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                browser.statusText = "Scroll the creator's Reels tab naturally, then tap Compile (burner account recommended)."
                browser.loadCreatorReelsGrid(username: creatorHandle)
            }
        }
    }
}
