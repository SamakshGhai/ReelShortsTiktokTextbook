import Foundation

struct TelegramUpdateResponse: Decodable {
    let ok: Bool
    let result: [TelegramUpdate]
}

struct TelegramUpdate: Decodable {
    let updateId: Int
    let message: TelegramMessage?
    let callbackQuery: TelegramCallbackQuery?

    enum CodingKeys: String, CodingKey {
        case updateId = "update_id"
        case message
        case callbackQuery = "callback_query"
    }
}

struct TelegramMessage: Decodable {
    let messageId: Int
    let chat: TelegramChat
    let text: String?

    enum CodingKeys: String, CodingKey {
        case messageId = "message_id"
        case chat
        case text
    }
}

struct TelegramChat: Decodable {
    let id: Int64
}

struct TelegramCallbackQuery: Decodable {
    let id: String
    let data: String?
    let message: TelegramMessage?
}

final class TelegramPoller {
    private let token: String
    private var lastUpdateId: Int {
        get { UserDefaults.standard.integer(forKey: "tg_last_update_id") }
        set { UserDefaults.standard.set(newValue, forKey: "tg_last_update_id") }
    }

    init(token: String) {
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func fetchUpdates() async throws -> [TelegramUpdate] {
        guard !token.isEmpty else { return [] }
        let offset = lastUpdateId > 0 ? "?offset=\(lastUpdateId + 1)&timeout=2" : "?timeout=2"
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/getUpdates\(offset)") else { return [] }

        let (data, _) = try await URLSession.shared.data(from: url)
        let decoded = try JSONDecoder().decode(TelegramUpdateResponse.self, from: data)
        if let maxId = decoded.result.map(\.updateId).max() {
            lastUpdateId = maxId
        }
        return decoded.result
    }

    func sendDestinationKeyboard(chatId: Int64, text: String) async {
        let buttons: [[[String: String]]] = [
            [
                ["text": "My Saves", "callback_data": "dest:My Saves"],
                ["text": "Auto-Detect", "callback_data": "dest:Auto-Detect"]
            ],
            [
                ["text": "Person A", "callback_data": "dest:Person A"],
                ["text": "Person B Compilation", "callback_data": "dest:Person B Compilation"]
            ]
        ]
        await postMessage(chatId: chatId, text: text, inlineKeyboard: buttons)
    }

    func sendBatchKeyboard(chatId: Int64, text: String) async {
        let buttons: [[[String: String]]] = [
            [
                ["text": "Run Now (1)", "callback_data": "batch:1"],
                ["text": "Wait for 10", "callback_data": "batch:10"],
                ["text": "Wait for 100", "callback_data": "batch:100"]
            ]
        ]
        await postMessage(chatId: chatId, text: text, inlineKeyboard: buttons)
    }

    func sendMessage(chatId: Int64, text: String) async {
        await postMessage(chatId: chatId, text: text, inlineKeyboard: nil)
    }

    func answerCallback(id: String) async {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/answerCallbackQuery") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["callback_query_id": id])
        _ = try? await URLSession.shared.data(for: req)
    }

    private func postMessage(chatId: Int64, text: String, inlineKeyboard: [[[String: String]]]?) async {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/sendMessage") else { return }
        var payload: [String: Any] = ["chat_id": chatId, "text": text]
        if let inlineKeyboard {
            payload["reply_markup"] = ["inline_keyboard": inlineKeyboard]
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        _ = try? await URLSession.shared.data(for: req)
    }
}
