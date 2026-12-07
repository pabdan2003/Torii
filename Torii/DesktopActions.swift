import AppKit
import CoreServices

struct TerminalCommand: Equatable, Sendable {
    let text: String
    let shell: String
    static let submittedMessage = "Terminal recibió los comandos. El progreso y el resultado se muestran en su ventana."
    static let failurePrefix = "No pude enviar los comandos."

    static func statusAnswer(to prompt: String, after turns: [ChatTurn]) -> String? {
        let question = prompt.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.")))
        guard question.wholeMatch(of: #/(?:(?:en )?donde (?:lo |los )?(?:ejecutaste|corriste)|(?:ya )?(?:lo |los )?(?:ejecutaste|corriste)(?: los comandos)?|se (?:ejecutaron los comandos|ejecuto(?: el comando)?)|(?:o sea que )?me mentiste(?:, no hiciste nada)?)/#) != nil else {
            return nil
        }
        let context = turns.suffix(8)
        for (index, turn) in context.enumerated().reversed() {
            let earlier = Array(context.prefix(index))
            guard (try? requested(in: turn.prompt, after: earlier)) != nil else { continue }
            if turn.isDesktopAction == true, let answer = turn.answer {
                if answer == submittedMessage {
                    return "Terminal confirmó que recibió los comandos. Torii todavía no tiene confirmación de que terminaron ni de su salida."
                }
                if answer.hasPrefix(failurePrefix) { return answer }
                if answer == "Abrí «Terminal»." {
                    return "Torii solo abrió Terminal. Los comandos de esa solicitud no se enviaron."
                }
            }
            return "En esa solicitud no hay una acción de Terminal registrada. Cualquier salida que afirmé haber obtenido en la respuesta del chat no estaba verificada."
        }
        return nil
    }

    static func requested(in prompt: String, after turns: [ChatTurn]) throws -> TerminalCommand? {
        let prefix = #"(?i)^\s*[¿¡]?(?:s[ií],?\s+)?(?:por favor,?\s+)?(?:(?:puedes|podr[ií]as|pod[eé]s)\s+)?(?:(?:abre|abr[ií]|abrite|abrir)\s+(?:(?:la|una)\s+)?terminal(?:\.app)?\s*,?\s*(?:y\s+)?)?(?:(?:pero\s+)?no\s+(?:ejecutaste|corriste)|ejec[uú]ta(?:r|los?)?|corre(?:r|los?)?)\b"#
        guard let wording = prompt.range(of: prefix, options: .regularExpression) else { return nil }
        let directive = prompt[wording].folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let raw = prompt[wording.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        let heading = String(raw.prefix { !$0.isNewline })
        let referenceHeading = heading.replacingOccurrences(
            of: #"(?i)\s+en\s+(?:la\s+)?terminal(?:\.app)?\s*([.:!?]?)$"#,
            with: "$1", options: .regularExpression
        )
        let subject = (referenceHeading + raw.dropFirst(heading.count)).replacingOccurrences(
            of: #"(?i)^(esto|eso|(?:(?:el|los|estos|esos)[ \t]+)?comandos?)[ \t]*,?[ \t]+por[ \t]+favor(?=[ \t]*(?::|\r?\n|$))"#,
            with: "$1", options: .regularExpression
        )
        let refersBack = subject.wholeMatch(of: #/(?i)[\s:]*(?:(?:los |estos |esos )?comandos?|el comando|eso|esto|lo anterior)?(?: (?:de arriba|anteriores))?[.?!:]*/#) != nil
        let hasTerminal = directive.contains("terminal") || heading != referenceHeading
        let commandLabel = #"(?i)^(?:(?:el )?comando|(?:(?:los|estos|esos) )?comandos)\b"#
        let explicitCommand = subject.range(of: commandLabel, options: .regularExpression) != nil
        let pastedCommand = subject.range(of: #"(?i)^(?:(?:esto|eso)[ \t]*)?(?::\s*|\r?\n\s*)"#, options: .regularExpression)
        let hasCommandDelimiter = pastedCommand.map { subject[$0].contains(":") } == true
        guard hasTerminal || explicitCommand || hasCommandDelimiter || !subject.isEmpty && refersBack
                || directive.hasSuffix("lo") || directive.hasSuffix("los") || subject.hasPrefix("`")
                || pastedCommand.map({ looksLikeShell(String(subject[$0.upperBound...])) }) == true else { return nil }

        if refersBack {
            let recent = turns.suffix(4).reversed()
            for turn in recent {
                if let supplied = try? requested(in: turn.prompt, after: []) { return supplied }
            }
            for turn in recent {
                for source in [turn.prompt, turn.answer ?? ""] {
                    let candidates = blocks(in: source)
                    if candidates.count == 1, let candidate = candidates.first { return candidate }
                    if candidates.count > 1 {
                        throw ChatError("Hay varios bloques de comandos en ese mensaje. Pega el que quieres ejecutar.")
                    }
                }
            }
            throw ChatError("Pega los comandos que quieres ejecutar en Terminal.")
        }

        let pasted = pastedCommand.map { String(subject[$0.upperBound...]) } ?? subject
        let command = pasted.replacingOccurrences(of: #"(?i)^esto\s*:\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: commandLabel + #"(?:\s*:\s*|\s+)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":")))
        if command.hasPrefix("```") {
            let candidates = blocks(in: command)
            if candidates.count == 1, let candidate = candidates.first { return candidate }
            throw ChatError("Pega un solo bloque completo de comandos de shell.")
        }
        if command.hasPrefix("`"), command.hasSuffix("`") {
            return try checked(String(command.dropFirst().dropLast()))
        }
        if command.contains("`") {
            throw ChatError("Encierra los comandos en un bloque de código o pégalos después de dos puntos.")
        }
        return try checked(command)
    }

    private static func looksLikeShell(_ text: String) -> Bool {
        text.hasPrefix("```") || text.range(
            of: #"(?m)^\s*(?:cd|mkdir|source|echo|printf|ls|pwd|python3?|pip3?|hf|brew|sw_vers|fastfetch)(?:\s|$)"#,
            options: .regularExpression
        ) != nil
    }

    private static func blocks(in source: String) -> [TerminalCommand] {
        let pattern = #"(?m)^ {0,3}```(bash|zsh|sh|shell|terminal)?[ \t]*\r?\n([\s\S]*?)^ {0,3}```[ \t]*\r?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap { match in
            guard let body = Range(match.range(at: 2), in: source) else { return nil }
            let tag = Range(match.range(at: 1), in: source).map { source[$0].lowercased() }
            let text = String(source[body])
            if tag == nil, !looksLikeShell(text) { return nil }
            let shell = tag.flatMap { ["bash", "sh", "zsh"].contains($0) ? $0 : nil } ?? "zsh"
            return try? checked(text, shell: shell)
        }
    }

    private static func checked(_ text: String, shell: String = "zsh") throws -> TerminalCommand {
        let command = text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, command.utf8.count <= 16_384,
              command.unicodeScalars.allSatisfy({
                  $0 == "\n" || $0 == "\t" || ($0.properties.generalCategory != .control
                      && $0.properties.generalCategory != .format)
              }) else {
            throw ChatError("Usa un bloque de comandos de hasta 16 KB sin caracteres de control.")
        }
        return TerminalCommand(text: command, shell: shell)
    }

    private static func terminalEvent(_ id: AEEventID) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: kAECoreSuite, eventID: id,
            targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: "com.apple.Terminal"),
            returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    func event(in tab: NSAppleEventDescriptor? = nil) -> NSAppleEventDescriptor {
        // A single command line preserves the whole script as literal data, including quotes and line breaks.
        let script = Data(("cd -- \"$HOME\"\n" + text).utf8).base64EncodedString()
        let invocation = "/bin/\(shell) -e -c \"$(/usr/bin/printf %s '\(script)' | /usr/bin/base64 -D)\""
        let event = Self.terminalEvent(0x646f7363) // dosc
        event.setParam(NSAppleEventDescriptor(string: invocation), forKeyword: keyDirectObject)
        if let tab { event.setParam(tab, forKeyword: keyAEFile) }
        return event
    }

    private static func send(_ event: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let reply = try event.sendEvent(options: [.waitForReply, .canInteract], timeout: 30)
        if let number = reply.paramDescriptor(forKeyword: keyErrorNumber), number.int32Value != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(number.int32Value))
        }
        return reply
    }

    private static func specifier(_ type: OSType, form: OSType, selector: NSAppleEventDescriptor,
                                  container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: type), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: form), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(selector, forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        return record.coerce(toDescriptorType: typeObjectSpecifier) ?? record
    }

    private static func get(_ property: OSType, of object: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let event = terminalEvent(kAEGetData)
        let reference = specifier(cProperty, form: OSType(formPropertyID),
                                  selector: NSAppleEventDescriptor(typeCode: property), container: object)
        event.setParam(reference, forKeyword: keyDirectObject)
        guard let value = try send(event).paramDescriptor(forKeyword: keyDirectObject) else {
            throw ChatError("Terminal no identificó la pestaña activa.")
        }
        return value
    }

    func dispatch() throws {
        do {
            let window = Self.specifier(cWindow, form: OSType(formAbsolutePosition),
                                        selector: NSAppleEventDescriptor(int32: 1), container: .null())
            let tab: NSAppleEventDescriptor
            do {
                tab = try Self.get(0x74636e74, of: window) // tcnt, selected tab
            } catch let error as NSError where error.code == errAENoSuchObject || error.code == errAEIllegalIndex {
                _ = try Self.send(event())
                return
            }
            let busy = try Self.get(0x62757379, of: tab).coerce(toDescriptorType: typeBoolean) // busy
            guard busy?.booleanValue == false else {
                throw ChatError("La pestaña activa de Terminal está ocupada. Espera a que termine o selecciona una pestaña libre.")
            }
            _ = try Self.send(event(in: tab))
        } catch let error as NSError where error.code == -1743 {
            throw ChatError("macOS bloqueó el control de Terminal. Revisa Configuración del Sistema → Privacidad y seguridad → Automatización → Torii.")
        } catch let error as NSError where error.code == -1712 {
            throw ChatError("Terminal no confirmó la recepción. Revisa su ventana antes de reintentar.")
        }
    }
}

enum FastfetchQuery {
    static func matches(_ text: String) -> Bool {
        let request = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.")))
        return request.wholeMatch(of: #/(?:por favor,? )?(?:abre|abri|abrite|abreme|abrime|abrir) (?:(?:una|la) )?terminal,? (?:y )?(?:ejecuta|corre|ejecutar) (?:el comando )?fastfetch(?:,? y (?:devuelveme|dame|muestrame|mandame) (?:una )?(?:foto|captura|imagen)(?: (?:del resultado|de lo que obtengas))?)?(?:,? por favor)?/#) != nil
    }

    static func read() throws -> String {
        let paths = ["/opt/homebrew/bin/fastfetch", "/usr/local/bin/fastfetch"]
        guard let binary = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw ChatError("No encontré Fastfetch en las rutas habituales de Homebrew.")
        }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(filePath: binary)
        process.arguments = ["--config", "none", "--pipe", "true", "--logo", "none",
                             "--structure", "OS:Host:Kernel:CPU:GPU:Memory"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, !output.isEmpty else {
            throw ChatError("Fastfetch no devolvió información del equipo.")
        }
        return output
    }
}

enum MacVersionQuery {
    static let command = "sw_vers -productVersion"
    static let guidance = "En Terminal, ejecuta \(command) para ver la versión instalada de macOS."

    static func asksForInstructions(_ text: String) -> Bool {
        normalized(text).wholeMatch(of: #/como (?:consult\w*|consulo|ve\w*|saber|comprobar|revisar|mostrar|obtener) (?:mi |la |que )?version de mac *os(?: (?:en|desde|con) (?:la )?terminal)?/#) != nil
    }

    static func requestsExecution(_ text: String, previousPrompt: String?) -> Bool {
        let opening = #/(?:abre|abri|abrir|abras) (?:(?:una|la) )?terminal(?:,)? y /#
        let request = normalized(text)
        if request.wholeMatch(of: #/(?:abre|abri|abrir|abras) (?:(?:una|la) )?terminal(?:,)? y ejecuta (?:el comando )?(?:\/usr\/bin\/)?sw_vers -productversion/#) != nil {
            return true
        }
        guard let previousPrompt, asksForInstructions(previousPrompt), let prefix = request.prefixMatch(of: opening) else { return false }
        return ["ejecutalo", "correlo", "ejecuta el comando"].contains(String(request[prefix.range.upperBound...]))
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "¿?¡!.")))
            .replacingOccurrences(of: #",? por favor$"#, with: "", options: .regularExpression)
    }

    static func read() throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/sw_vers")
        process.arguments = ["-productVersion"]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let version = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0, !version.isEmpty else {
            throw ChatError("No pude leer la versión de macOS.")
        }
        return version
    }
}

enum DesktopIntent: Equatable {
    case capture(screen: Bool)
    case openApp(String)
    case findApp(String)
    case search(query: String, browser: String, site: SearchSite)
    case openPage(app: String, destination: String)
    case openDocument(app: String, name: String)
    case runShortcut(app: String?, name: String)
    case useApp(app: String, instruction: String)
    case spotify(SpotifyRequest)

    init?(text: String) {
        var command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.contains(where: \.isNewline) else { return nil }
        command = command.trimmingCharacters(in: CharacterSet(charactersIn: "¿¡?!."))
        command = command.replacingOccurrences(of: #"^(?:hola(?: +torii)?|torii)[,!:]+ +"#, with: "",
                                               options: [.regularExpression, .caseInsensitive])
        let conversationalPrefix = #"^(?:[¿¡]*(?:(?:(?:me )?(?:puedes|pod[eé]s|podr[ií]as)|quiero que|por favor)[ ,]+|(?:interesante|perfecto|excelente|bien|vale|ok(?:ay)?|genial|listo|gracias|entendido|de acuerdo|est[aá] bien) *[,!.]+ *))+[¿¡]*"#
        command = command.replacingOccurrences(of: conversationalPrefix, with: "",
                                               options: [.regularExpression, .caseInsensitive, .diacriticInsensitive])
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
        if let lookup = command.wholeMatch(of: #/(?i)(?:hay +(?:una +)?(?:app|aplicaci[oó]n) +(?:llamada|que se llama) +(.+?)(?:, +¿?(?:la ves|la encuentras))?|(?:ves|encuentras|tengo instalada|est[aá] instalada) +(?:la +)?(?:app +|aplicaci[oó]n +)(.+))/#),
           let name = (lookup.1 ?? lookup.2).flatMap({ Self.appName(String($0)) }) {
            self = .findApp(name)
            return
        }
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
            of: #"^(?:abre(?:me)?|abr[ií](?:me)?|abrir(?:me)?|abras|inicia|iniciar|inicies|lanza|lanzar|lances|usa|usar|uses)\s+(?:(?:la )?(?:app|aplicaci[oó]n)\s+)?"#,
            options: [.regularExpression, .caseInsensitive, .diacriticInsensitive]
        ) else { return nil }
        let installContext = #"[,;] *(?:ya +)?(?:est[aá] +instalad[ao]|(?:la|lo) +tengo +instalad[ao])(?: +(?:aqu[ií]|en +(?:(?:este|esta|mi|el|la) +)?(?:mac|equipo|computadora|ordenador)))?$"#
        let rest = String(command[prefix.upperBound...]).replacingOccurrences(
            of: installContext, with: "", options: [.regularExpression, .caseInsensitive, .diacriticInsensitive]
        )
        if let page = rest.wholeMatch(of: #/(?i)(.+?) +(en|con) +(?:la +|el +)?(?:p[aá]gina|sitio|web)(?: +web)?(?: +de)? +(.+)/#),
           let app = Self.appName(String(page.1)) {
            self = .openPage(app: app, destination: String(page.3))
            return
        }
        if let page = rest.wholeMatch(of: #/(?i)en +(.+?) +(?:la +|el +)?(?:p[aá]gina|sitio|web)(?: +web)?(?: +de)? +(.+)/#),
           let app = Self.appName(String(page.1)) {
            self = .openPage(app: app, destination: String(page.2))
            return
        }
        if let page = rest.wholeMatch(of: #/(?i)(?:la +|el +)?(?:p[aá]gina|sitio|web)(?: +web)?(?: +de)? +(.+?) +en +(.+)/#),
           let app = Self.appName(String(page.2)) {
            self = .openPage(app: app, destination: String(page.1))
            return
        }
        if let page = rest.wholeMatch(of: #/(?i)(.+?) +en +(\S+)/#),
           let app = Self.appName(String(page.1)), WebDestination.explicitURL(String(page.2)) != nil {
            self = .openPage(app: app, destination: String(page.2))
            return
        }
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
        if let page = instruction.wholeMatch(of: #/(?i)(?:abre|abr[íi]|abrir|abras|visita|visitar|ve a|ir a|entra a|entra en|navega a|navegar a) +(?:la +)?(?:(?:p[aá]gina|web|sitio)(?: +web)?(?: +de)? +)?(.+)/#) {
            let destination = String(page.1).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"«»“”")))
            if instruction.range(of: #"(?i)(?:p[aá]gina|sitio|web|visita|ve a|entra|navega)"#, options: .regularExpression) != nil
                || WebDestination.explicitURL(destination) != nil {
                return .openPage(app: app, destination: destination)
            }
        }
        return .useApp(app: app, instruction: instruction)
    }
}

enum SpotifyRequest: Equatable {
    case search(String, playbackRequested: Bool)
    case personalTop
    case wrapped(Int?)

    static let wrappedURL = URL(string: "https://www.spotify.com/wrapped/")!

    static func isMentioned(in text: String) -> Bool {
        text.firstMatch(of: #/(?i)\b(?:spotify|wrapped)\b/#) != nil
    }

    static func searchURL(for query: String) -> URL? {
        let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return query.addingPercentEncoding(withAllowedCharacters: unreserved)
            .flatMap { URL(string: "spotify:search:\($0)") }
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
            "mariano galvez": "https://umg.edu.gt/",
            "la mariano galvez": "https://umg.edu.gt/",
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
    func open() async throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    private static func bookmarkKey(_ name: String) -> String {
        "toriiAppLocation." + name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func selected(at url: URL) throws -> DesktopApp {
        guard url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url),
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              bundle.executableURL != nil else { throw ChatError("Selecciona una aplicación de macOS (.app).") }
        return DesktopApp(name: NSWorkspace.shared.localizedName(for: url) ?? url.deletingPathExtension().lastPathComponent, url: url)
    }

    static func remember(_ url: URL, as name: String) throws {
        let data = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey(name))
    }

    @MainActor
    static func resolve(_ name: String) -> DesktopApp? {
        let name = name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
        if let app = resolveExact(name) { return app }
        let withoutArticle = name.replacingOccurrences(of: #"^(?:el|la|los|las|un|una|unos|unas)\s+"#, with: "",
                                                       options: [.regularExpression, .caseInsensitive])
        return withoutArticle == name ? nil : resolveExact(withoutArticle)
    }

    static func indexedAppURLs(named name: String) -> [URL] {
        let trimmed = name.replacingOccurrences(of: #"^(?:el|la|un|una) +"#, with: "",
                                                 options: [.regularExpression, .caseInsensitive])
        let names = Set([name, trimmed]).map { value in
            value.lowercased().hasSuffix(".app") ? String(value.dropLast(4)) : value
        }
        guard names.allSatisfy({ $0.rangeOfCharacter(from: CharacterSet(charactersIn: "\"\\*?")) == nil }) else { return [] }
        let terms = names.map { "(kMDItemFSName == \"\($0).app\"cd || kMDItemDisplayName == \"\($0)\"cd)" }
        let predicate = "(\(terms.joined(separator: " || "))) && kMDItemContentTypeTree == \"com.apple.application-bundle\""
        guard let query = MDQueryCreate(nil, predicate as CFString, nil, nil) else { return [] }
        MDQuerySetMaxCount(query, 16)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            guard let result = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(result).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String else { return nil }
            return URL(filePath: path).resolvingSymlinksInPath()
        }
    }

    @MainActor
    private static func resolveExact(_ name: String) -> DesktopApp? {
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
            "spotify": "com.spotify.client",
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
        if ["moon", "moon eda"].contains(key), let url = MoonBridge.applicationURL() {
            return DesktopApp(name: "Moon", url: url)
        }
        if let id = systemApps[key], let url = workspace.urlForApplication(withBundleIdentifier: id) {
            return DesktopApp(name: workspace.localizedName(for: url) ?? name, url: url)
        }

        if let running = workspace.runningApplications.first(where: {
            $0.localizedName?.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }), let url = running.bundleURL {
            return DesktopApp(name: running.localizedName ?? name, url: url)
        }

        if let data = UserDefaults.standard.data(forKey: bookmarkKey(name)) {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                  relativeTo: nil, bookmarkDataIsStale: &stale), !stale {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let app = try? selected(at: url) { return app }
            }
        }

        let folders = [
            URL(filePath: "/Applications"), URL(filePath: "/System/Applications"),
            URL(filePath: "/System/Applications/Utilities"),
            URL(filePath: "/System/Cryptexes/App/System/Applications"),
            (FileManager.default.homeDirectory(forUser: NSUserName()) ?? FileManager.default.homeDirectoryForCurrentUser)
                .appending(path: "Applications")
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
