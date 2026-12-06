import SwiftUI
import WebKit

@MainActor
final class SavedReelsBrowserController: ObservableObject {
    let webView: WKWebView
    @Published var statusText: String = "Log in if needed, then navigate to your Saved Posts grid."
    @Published var isRunning: Bool = false

    init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        self.webView = WKWebView(frame: .zero, configuration: config)
        self.webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 Safari/604.1"
    }

    func loadSavedGrid(username: String) {
        let clean = username.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "@", with: "")
        let target = clean.isEmpty
            ? "https://www.instagram.com/"
            : "https://www.instagram.com/\(clean)/saved/all-posts/"
        if let url = URL(string: target) {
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
            const links = Array.from(document.querySelectorAll('a[href*="/reel/"], a[href*="/p/"]'));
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

    /// Stage 3 Bulk Grid Unsave: taps "Select", checks only the shortcodes confirmed saved in Obsidian, and clicks "Unsave"
    func bulkUnsaveOnGrid(savedShortcodes: [String]) async -> String {
        guard !savedShortcodes.isEmpty else { return "No saved shortcodes to unsave." }
        let codesJSON = (try? String(data: JSONEncoder().encode(savedShortcodes), encoding: .utf8)) ?? "[]"

        // Step 1: Click top-right "Select" button on Saved grid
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
        guard clickedSelect else {
            return "Could not find 'Select' button on Saved grid (ensure you are on /saved/all-posts/)."
        }

        try? await Task.sleep(nanoseconds: 1_200_000_000)

        // Step 2: Select each verified shortcode tile
        let checkTilesJS = """
        (() => {
            const codes = \(codesJSON);
            let checked = 0;
            for (const code of codes) {
                const link = document.querySelector(`a[href*="/reel/${code}/"], a[href*="/p/${code}/"]`);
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
        guard checkedCount > 0 else {
            return "No matching thumbnails found on grid to select."
        }

        try? await Task.sleep(nanoseconds: 1_200_000_000)

        // Step 3: Click bottom "Unsave" bar and confirm dialog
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
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        return "Bulk Unsave \(result) for \(checkedCount) post(s)."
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
                            browser.statusText = "Saved \(savedCodes.count) to Obsidian. Running bulk grid unsave..."
                            let unsaveMsg = await browser.bulkUnsaveOnGrid(savedShortcodes: savedCodes)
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
