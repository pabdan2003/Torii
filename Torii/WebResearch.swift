import Foundation
import Security

enum WebResearch {
    private static let userAgent = "Torii/0.9.0 (https://github.com/pabdan2003/Torii)"

    static func validAutomaticQuery(_ query: String, maxLength: Int = 180) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return !term.isEmpty && term.count <= maxLength
            && term.range(of: #"[@/\\]|(?:contrase[ñn]a|password|api[ _-]?key|credencial|privad[oa])"#,
                          options: [.regularExpression, .caseInsensitive]) == nil
    }

    static func search(_ query: String) async throws -> [ChatWebSource] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, term.count <= 600 else {
            throw ChatError("Escribe una consulta de internet de entre 1 y 600 caracteres.")
        }
        let sources: [ChatWebSource]
        if let token = SearchCredential.load() {
            sources = try await brave(term, token: token)
        } else {
            sources = try await wikipedia(term)
        }
        guard !sources.isEmpty else { throw ChatError("La búsqueda no devolvió fuentes con texto. Prueba con términos más específicos.") }
        return sources
    }

    private static func wikipedia(_ term: String) async throws -> [ChatWebSource] {
        struct Page: Decodable {
            let pageid: Int?
            let index: Int?
            let title: String
            let extract: String?
        }
        struct Query: Decodable { let pages: [Page] }
        struct Reply: Decodable { let query: Query? }
        let query = [
            "action": "query", "generator": "search", "gsrsearch": term, "gsrnamespace": "0", "gsrlimit": "2",
            "prop": "extracts", "exintro": "1", "explaintext": "1", "exchars": "1000", "format": "json", "formatversion": "2"
        ]
        let url = makeURL(host: "es.wikipedia.org", path: "/w/api.php", query: query)
        let reply = try await load(Reply.self, request: URLRequest(url: url))
        return (reply.query?.pages ?? []).sorted { ($0.index ?? Int.max) < ($1.index ?? Int.max) }.compactMap { page in
            guard let id = page.pageid, id > 0, let excerpt = page.extract, !excerpt.isEmpty else { return nil }
            return ChatWebSource(title: page.title, url: makeURL(host: "es.wikipedia.org", path: "/w/index.php",
                                                                 query: ["curid": String(id)]),
                                 excerpt: String(excerpt.prefix(1100)))
        }
    }

    private static func brave(_ term: String, token: String) async throws -> [ChatWebSource] {
        struct Entry: Decodable { let title: String; let url: String; let description: String? }
        struct Results: Decodable { let results: [Entry] }
        struct Reply: Decodable { let web: Results? }
        let url = makeURL(host: "api.search.brave.com", path: "/res/v1/web/search",
                          query: ["q": term, "count": "4", "search_lang": "es", "country": "ALL", "text_decorations": "false"])
        var request = URLRequest(url: url)
        request.setValue(token, forHTTPHeaderField: "X-Subscription-Token")
        let reply = try await load(Reply.self, request: request)
        return (reply.web?.results ?? []).prefix(4).compactMap { item in
            guard let url = URL(string: item.url), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
                  url.host != nil, url.user == nil, url.password == nil,
                  let excerpt = item.description, !excerpt.isEmpty else { return nil }
            return ChatWebSource(title: String(item.title.prefix(160)), url: url, excerpt: String(excerpt.prefix(700)))
        }
    }

    private static func makeURL(host: String, path: String, query: [String: String]) -> URL {
        var url = URLComponents()
        url.scheme = "https"
        url.host = host
        url.path = path
        url.queryItems = query.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return url.url!
    }

    private static func load<T: Decodable>(_ type: T.Type, request: URLRequest) async throws -> T {
        var request = request
        request.timeoutInterval = 15
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ChatError("El buscador no devolvió una respuesta válida.") }
        switch http.statusCode {
        case 200:
            return try JSONDecoder().decode(type, from: data)
        case 401, 403:
            throw ChatError("El buscador rechazó la consulta. Revisa la clave de Brave Search en Configuración si la tienes activada.")
        case 429:
            throw ChatError("El buscador alcanzó su límite de consultas. Reintenta más tarde.")
        default:
            throw ChatError("El buscador devolvió un error HTTP \(http.statusCode).")
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

enum SearchCredential {
    private static var item: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.pabdan2003.torii.search",
         kSecAttrAccount as String: "brave"]
    }

    static func load() -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess, let data = value as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String) throws {
        let data = Data(token.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        let query = item
        let status: OSStatus
        if data.isEmpty {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            let fields = [kSecValueData as String: data]
            let updated = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
            status = updated == errSecItemNotFound
                ? SecItemAdd(query.merging(fields) { _, latest in latest } as CFDictionary, nil) : updated
        }
        guard status == errSecSuccess else { throw ChatError("No se pudo guardar la clave en el Llavero de macOS (\(status)).") }
    }
}
