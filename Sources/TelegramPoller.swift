import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class TelegramPoller {
    let token: String
    private let defaults = UserDefaults.standard
    private let offsetKey = "tg_last_update_id"

    private var lastUpdateId: Int {
        get { defaults.integer(forKey: offsetKey) }
        set { defaults.set(newValue, forKey: offsetKey) }
    }

    init(token: String) {
        self.token = token
    }

    func fetchUpdates(timeout: Int = 10) async throws -> [TGUpdate] {
        var components = URLComponents(string: "https://api.telegram.org/bot\(token)/getUpdates")!
        components.queryItems = [
            URLQueryItem(name: "offset", value: "\(lastUpdateId)"),
            URLQueryItem(name: "timeout", value: "\(timeout)"),
            URLQueryItem(name: "allowed_updates", value: "[\"message\",\"callback_query\"]")
        ]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = TimeInterval(timeout + 5)

        let (data, _) = try await URLSession.shared.data(for: request)
        let decoded = try JSONDecoder().decode(TGUpdatesResponse.self, from: data)
        let updates = decoded.result ?? []

        if let maxId = updates.map(\.update_id).max() {
            lastUpdateId = max(lastUpdateId, maxId + 1)
        }
        return updates
    }

    func sendDestinationKeyboard(chatId: Int64, text: String) async {
        let payload: [String: Any] = [
            "chat_id": chatId,
            "text": text,
            "reply_markup": [
                "inline_keyboard": [
                    [
                        ["text": "My Saves", "callback_data": "dest:My Saves"],
                        ["text": "Auto-Detect", "callback_data": "dest:Auto-Detect"]
                    ],
                    [
                        ["text": "Person A", "callback_data": "dest:Person A"],
                        ["text": "Person B", "callback_data": "dest:Person B"]
                    ]
                ]
            ]
        ]
        await postJSON(method: "sendMessage", payload: payload)
    }

    func sendBatchKeyboard(chatId: Int64, text: String) async {
        let payload: [String: Any] = [
            "chat_id": chatId,
            "text": text,
            "reply_markup": [
                "inline_keyboard": [
                    [
                        ["text": "Run Now (1)", "callback_data": "batch:1"],
                        ["text": "Wait for 10", "callback_data": "batch:10"],
                        ["text": "Wait for 100", "callback_data": "batch:100"]
                    ]
                ]
            ]
        ]
        await postJSON(method: "sendMessage", payload: payload)
    }

    func sendMessage(chatId: Int64, text: String) async {
        await postJSON(method: "sendMessage", payload: ["chat_id": chatId, "text": text])
    }

    func answerCallback(id: String) async {
        await postJSON(method: "answerCallbackQuery", payload: ["callback_query_id": id])
    }

    private func postJSON(method: String, payload: [String: Any]) async {
        guard let url = URL(string: "https://api.telegram.org/bot\(token)/\(method)"),
              let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        _ = try? await URLSession.shared.data(for: request)
    }
}

struct TGUpdatesResponse: Decodable {
    let ok: Bool
    let result: [TGUpdate]?
}

struct TGUpdate: Decodable {
    let update_id: Int
    let message: TGMessage?
    let callbackQuery: TGCallbackQuery?

    enum CodingKeys: String, CodingKey {
        case update_id
        case message
        case callbackQuery = "callback_query"
    }
}

struct TGMessage: Decodable {
    let message_id: Int
    let chat: TGChat
    let text: String?
}

struct TGCallbackQuery: Decodable {
    let id: String
    let message: TGMessage?
    let data: String?
}

struct TGChat: Decodable {
    let id: Int64
}
