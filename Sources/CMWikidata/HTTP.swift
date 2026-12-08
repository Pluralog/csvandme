import Foundation

/// Gemeinsame Einstellungen für alle Wikidata-Anfragen.
public enum WikidataConfig {
    /// Kontakt im User-Agent (Wikimedia-Richtlinie) — öffentliche Projekt-URL.
    public static let contactURL = "https://cividata.org"

    public static var userAgent: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return "CSVandMe/\(v) (\(contactURL))"
    }

    public static let defaultReconEndpoint = "https://wikidata-reconciliation.wmcloud.org"
    public static let apiURL = URL(string: "https://www.wikidata.org/w/api.php")!

    /// Spracheinstellung aus den Einstellungen: „de“ → [de, en, mul].
    public static func languages(_ primary: String) -> [String] {
        var out = [primary.isEmpty ? "de" : primary.lowercased()]
        for l in ["en", "mul"] where !out.contains(l) { out.append(l) }
        return out
    }
}

public enum WikidataError: LocalizedError {
    case http(Int, String)
    case badResponse(String)
    case api(String)

    public var errorDescription: String? {
        switch self {
        case .http(let code, let host): "\(host) antwortet mit HTTP \(code)."
        case .badResponse(let host): "Unerwartete Antwort von \(host)."
        case .api(let m): "Wikidata meldet: \(m)"
        }
    }
}

/// HTTP mit User-Agent, Zeitlimit und Wiederholung bei 429/5xx/maxlag.
/// Ephemere Sitzung: Antworten (die Zellwerte enthalten können) landen nicht im URL-Cache.
public final class WDHTTP: @unchecked Sendable {
    public static let shared = WDHTTP()

    let session: URLSession

    init() {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.httpAdditionalHeaders = ["User-Agent": WikidataConfig.userAgent, "Accept": "application/json"]
        c.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: c)
    }

    public func get(_ url: URL) async throws -> Data {
        try await send(URLRequest(url: url))
    }

    public func postForm(_ url: URL, _ fields: [String: String]) async throws -> Data {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        var comps = URLComponents()
        comps.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        // „+“ wäre in Formularen ein Leerzeichen
        let body = (comps.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        r.httpBody = Data(body.utf8)
        return try await send(r)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        var delay: Double = 1
        var attempt = 0
        while true {
            attempt += 1
            try Task.checkCancellation()
            let (data, resp) = try await session.data(for: request)
            let host = request.url?.host ?? "Server"
            guard let http = resp as? HTTPURLResponse else { throw WikidataError.badResponse(host) }
            let retryable = http.statusCode == 429 || http.statusCode == 502 || http.statusCode == 503 || http.statusCode == 504
            let maxlag = http.statusCode == 200 && Self.isMaxlag(data)
            if (retryable || maxlag) && attempt < 5 {
                let after = (http.value(forHTTPHeaderField: "Retry-After")).flatMap(Double.init) ?? delay
                try await Task.sleep(nanoseconds: UInt64(min(30, max(1, after)) * 1_000_000_000))
                delay *= 2
                continue
            }
            guard (200..<300).contains(http.statusCode) else { throw WikidataError.http(http.statusCode, host) }
            return data
        }
    }

    static func isMaxlag(_ data: Data) -> Bool {
        guard data.count < 4096,
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let e = o["error"] as? [String: Any] else { return false }
        return e["code"] as? String == "maxlag"
    }
}
