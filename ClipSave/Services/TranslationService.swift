import Foundation

enum TranslationService {
    static let languages: [(code: String, key: String)] = [
        ("zh", "zh"), ("en", "en"), ("fr", "fr"), ("de", "de"), ("es", "es"),
        ("it", "it"), ("ru", "ru"), ("pt", "pt"), ("vi", "vi"), ("th", "th"), ("ms", "ms")
    ]

    static func translate(text: String, from: String, to: String) async -> String {
        guard let url = URL(string: "https://transmart.qq.com/api/imt") else { return text }
        let nowMillis = Int(Date().timeIntervalSince1970 * 1000)
        let payload: [String: Any] = [
            "header": [
                "fn": "auto_translation",
                "client_key": "browser-firefox-110.0.0-Windows 10-942844b6-8ddf-4e41-8851-b590f5022200-1685073533939"
            ],
            "type": "plain",
            "model_category": "normal",
            "source": [
                "lang": from,
                "text_list": [text]
            ],
            "target": [
                "lang": to
            ]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return text }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = 20
        request.setValue("https://transmart.qq.com", forHTTPHeaderField: "Origin")
        request.setValue("https://transmart.qq.com", forHTTPHeaderField: "Referer")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/107.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("client_key=browser-firefox-110.0.0-Windows 10-942844b6-8ddf-4e41-8851-b590f5022201-\(nowMillis)", forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let arr = json["auto_translation"] as? [Any], let first = arr.first as? String {
                return first
            }
        } catch {
            // Return original text on failure (matches old behavior)
        }
        return text
    }
}
