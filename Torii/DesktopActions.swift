import AppKit

enum DesktopIntent: Equatable {
    case capture(screen: Bool)
    case openApp(String)
    case search(query: String, browser: String, site: SearchSite)
    case openPage(app: String, destination: String)
    case openDocument(app: String, name: String)
    case runShortcut(app: String?, name: String)
    case useApp(app: String, instruction: String)

    init?(text: String) {
        var command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.contains(where: \.isNewline) else { return nil }
        command = command.trimmingCharacters(in: CharacterSet(charactersIn: "¿¡?!."))
        command = command.replacingOccurrences(
            of: #"^(?:(?:puedes|podr[ií]as|quiero que|por favor)[ ,]+)+"#,
            with: "", options: [.regularExpression, .caseInsensitive, .diacriticInsensitive]
        )
        let normalized = command.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if normalized.range(
            of: #"^(?:(?:toma|tomar|tomes|haz|hacer|hagas|saca|sacar|saques|adjunta|adjuntar) (?:una )?(?:captura(?: de [\p{L}\p{N} ._-]{1,64})?|screenshot)(?:,? por favor)?|captura (?:mi |la )?(?:pantalla|ventana|escritorio)|que ves en (?:mi |la )?pantalla)$"#,
            options: .regularExpression
        ) != nil {
            self = .capture(screen: normalized.contains("pantalla") || normalized.contains("escritorio"))
            return
        }
        command = command.replacingOccurrences(of: #",? por favor$"#, with: "",
                                               options: [.regularExpression, .caseInsensitive])
        if let action = Self.shortcut(in: command, app: nil) { self = action; return }
        if let use = command.wholeMatch(of: #/(?i)(?:en|con) +(.+?), +(.+)/#),
           let app = Self.appName(String(use.1)) {
            self = Self.operation(in: String(use.2), app: app)
            return
        }
        if let search = command.wholeMatch(of: #/(?i)(?:busca|buscar|busques|b[uú]scame) +(.+?) +en +(Safari|Zen(?: Browser)?|(?:Google )?Chrome|Firefox|(?:Microsoft )?Edge|Brave|Opera|Vivaldi)/#),
           let app = Self.appName(String(search.2)), !search.1.trimmingCharacters(in: .whitespaces).isEmpty {
            self = .search(query: String(search.1), browser: app, site: .google)
            return
        }
        guard let prefix = command.range(
            of: #"^(?:abre|abrir|abras|inicia|iniciar|inicies|lanza|lanzar|lances|usa|usar|uses)[ ]+(?:(?:la )?(?:app|aplicaci[oó]n)[ ]+)?"#,
            options: [.regularExpression, .caseInsensitive]
        ) else { return nil }
        let rest = String(command[prefix.upperBound...])
        if let use = rest.wholeMatch(of: #/(?i)(.+?)(?:, +| +y +| +para +)(.+)/#),
           let app = Self.appName(String(use.1)) {
            self = Self.operation(in: String(use.2), app: app)
            return
        }
        guard let name = Self.appName(rest) else { return nil }
        self = .openApp(name)
    }

    private static func appName(_ text: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"«»“”")))
        guard !name.isEmpty, name.count <= 80,
              name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:;<>|")) == nil else { return nil }
        return name
    }

    private static func shortcut(in instruction: String, app: String?) -> Self? {
        guard let shortcut = instruction.wholeMatch(of: #/(?i)(?:ejecuta|ejecutar|corre|correr) +(?:el +)?atajo +(.+)/#)
        else { return nil }
        let name = shortcut.1.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"«»“”")))
        guard !name.isEmpty, name.count <= 120 else { return nil }
        return .runShortcut(app: app, name: name)
    }

    private static func operation(in instruction: String, app: String) -> Self {
        if let action = shortcut(in: instruction, app: app) { return action }
        if let search = instruction.wholeMatch(of: #/(?i)(?:busca|buscar|busques|b[uú]scame) +(.+)/#) {
            let body = String(search.1)
            if let specific = body.wholeMatch(of: #/(?i)(.+?) +en +(YouTube|Google)/#),
               let site = SearchSite(rawValue: specific.2.lowercased()) {
                return .search(query: String(specific.1), browser: app, site: site)
            }
            return .search(query: body, browser: app, site: .google)
        }
        if let document = instruction.wholeMatch(of: #/(?i)(?:abre|abrir|abras|carga|cargar|importa|importar) +(?:el |un )?(?:archivo|documento|pdf)(?: +(.+))?/#) {
            return .openDocument(app: app, name: String(document.1 ?? ""))
        }
        if let page = instruction.wholeMatch(of: #/(?i)(?:abre|abrir|abras|visita|visitar|ve a|ir a|entra a|entra en|navega a|navegar a) +(?:la +)?(?:(?:p[aá]gina|web|sitio)(?: +web)?(?: +de)? +)?(.+)/#) {
            let destination = String(page.1).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"«»“”")))
            if instruction.range(of: #"(?i)(?:p[aá]gina|sitio|web|visita|ve a|entra|navega)"#, options: .regularExpression) != nil
                || WebDestination.explicitURL(destination) != nil {
                return .openPage(app: app, destination: destination)
            }
        }
        return .useApp(app: app, instruction: instruction)
    }
}

enum SearchSite: String {
    case google, youtube

    var title: String { self == .youtube ? "YouTube" : "Google" }

    func url(for query: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = self == .youtube ? "www.youtube.com" : "www.google.com"
        parts.path = self == .youtube ? "/results" : "/search"
        parts.queryItems = [URLQueryItem(name: self == .youtube ? "search_query" : "q", value: query)]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }
}

enum WebDestination {
    static func explicitURL(_ text: String) -> URL? {
        guard !text.isEmpty, text.count <= 2048, !text.contains(where: \.isWhitespace),
              !text.contains("\\") else { return nil }
        let candidate = text.contains("://") ? text : "https://" + text
        guard let parts = URLComponents(string: candidate),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = parts.host, host.contains("."), !host.hasSuffix("."),
              parts.user == nil, parts.password == nil else { return nil }
        return parts.url
    }

    static func url(for name: String) -> URL? {
        if let url = explicitURL(name) { return url }
        let key = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let sites = [
            "la universidad mariano galvez": "https://umg.edu.gt/",
            "universidad mariano galvez": "https://umg.edu.gt/",
            "universidad mariano galvez de guatemala": "https://umg.edu.gt/",
            "la universidad mariano galvez de guatemala": "https://umg.edu.gt/",
            "umg": "https://umg.edu.gt/",
            "youtube": "https://www.youtube.com/",
            "google": "https://www.google.com/"
        ]
        return sites[key].flatMap(URL.init(string:))
    }
}

func shortcutURL(named name: String) -> URL? {
    var parts = URLComponents()
    parts.scheme = "shortcuts"
    parts.host = "run-shortcut"
    parts.queryItems = [URLQueryItem(name: "name", value: name)]
    parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    return parts.url
}

struct DesktopApp {
    let name: String
    let url: URL

    @MainActor
    static func resolve(_ name: String) -> DesktopApp? {
        let workspace = NSWorkspace.shared
        let systemApps = [
            "finder": "com.apple.finder",
            "safari": "com.apple.Safari",
            "zen": "app.zen-browser.zen",
            "zen browser": "app.zen-browser.zen",
            "chrome": "com.google.Chrome",
            "firefox": "org.mozilla.firefox",
            "edge": "com.microsoft.edgemac",
            "brave": "com.brave.Browser",
            "atajos": "com.apple.shortcuts",
            "calculadora": "com.apple.calculator",
            "calculator": "com.apple.calculator",
            "notas": "com.apple.Notes",
            "notes": "com.apple.Notes",
            "terminal": "com.apple.Terminal",
            "ajustes": "com.apple.systempreferences",
            "configuracion del sistema": "com.apple.systempreferences",
            "textedit": "com.apple.TextEdit"
        ]
        let key = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if let id = systemApps[key], let url = workspace.urlForApplication(withBundleIdentifier: id) {
            return DesktopApp(name: workspace.localizedName(for: url) ?? name, url: url)
        }

        let folders = [
            URL(filePath: "/Applications"), URL(filePath: "/System/Applications"),
            URL(filePath: "/System/Applications/Utilities"),
            FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications")
        ]
        for folder in folders {
            let entries = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.localizedNameKey], options: .skipsHiddenFiles
            )) ?? []
            for url in entries where url.pathExtension.lowercased() == "app" {
                let localized = workspace.localizedName(for: url)
                let filename = url.deletingPathExtension().lastPathComponent
                if [localized, filename, Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleName") as? String]
                    .compactMap({ $0 }).contains(where: {
                    $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                }) {
                    return DesktopApp(name: localized ?? filename, url: url)
                }
            }
        }
        return nil
    }
}

private extension NSWorkspace {
    func localizedName(for url: URL) -> String? {
        let values = try? url.resourceValues(forKeys: [.localizedNameKey])
        return values?.localizedName.map { ($0 as NSString).deletingPathExtension }
    }
}
