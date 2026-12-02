import Foundation

struct SourceSnapshot: Sendable {
    static let maximumBytes = 16_384
    let url: URL
    let bytes: Data
    let text: String
    let access: URL

    init(url: URL, access: URL? = nil) throws {
        let scoped = access ?? url
        let accessed = scoped.startAccessingSecurityScopedResource()
        defer { if accessed { scoped.stopAccessingSecurityScopedResource() } }
        let bytes = try Self.read(url)
        guard let text = String(data: bytes, encoding: .utf8), !text.contains("\0") else {
            throw ChatError("Elige un archivo de texto UTF-8.")
        }
        self.url = url
        self.access = scoped
        self.bytes = bytes
        self.text = text
    }

    func apply(_ text: String) throws {
        let accessed = access.startAccessingSecurityScopedResource()
        defer { if accessed { access.stopAccessingSecurityScopedResource() } }
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<Void, any Error>?
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { coordinatedURL in
            result = Result {
                try validateUnchanged(at: coordinatedURL)
                guard !text.isEmpty || self.text.isEmpty else {
                    throw ChatError("Para reemplazar un archivo por contenido vacío, haz el cambio en un editor de texto.")
                }
                try Data(text.utf8).write(to: coordinatedURL, options: .atomic)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw ChatError("No se pudo coordinar la escritura del archivo.") }
        try result.get()
    }

    func validateUnchanged(at location: URL) throws {
        guard try Self.read(location) == bytes else {
            throw ChatError("El archivo cambió desde que lo abriste. Vuelve a cargarlo o guarda la propuesta como copia.")
        }
    }

    private static func read(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw ChatError("Elige un archivo de texto individual.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        guard data.count <= maximumBytes else {
            throw ChatError("Esta versión admite archivos de texto de hasta 16 KB. Para archivos mayores, trabaja con un fragmento.")
        }
        return data
    }

    func literalRevision(for instruction: String) -> String? {
        let instruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let change = #/(?i)(?:^|[.!:;] +)(?:cambia|reemplaza|sustituye) +(?:el texto +)?(.+?) +por +(.+?)(?:, +sin hacer otros cambios)?[.!]?$/#
        guard let match = instruction.firstMatch(of: change) else { return nil }
        let boundaries = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'«»“”`"))
        let previous = match.1.trimmingCharacters(in: boundaries)
        let next = match.2.trimmingCharacters(in: boundaries)
        guard !previous.isEmpty, !next.isEmpty, previous != next,
              !next.contains(where: { ",;".contains($0) }), !next.localizedCaseInsensitiveContains(" y "),
              let occurrence = text.range(of: previous, options: .literal) else { return nil }
        // A plain request for one replacement is unambiguous only when the text appears once.
        guard text.range(of: previous, options: .literal, range: occurrence.upperBound..<text.endIndex) == nil
        else { return nil }
        var revision = text
        revision.replaceSubrange(occurrence, with: next)
        return revision
    }

    static func cleanProposal(_ response: String, filename: String) -> String {
        var code = response
        if let lineEnd = code.firstIndex(of: "\n"),
           code[..<lineEnd].trimmingCharacters(in: CharacterSet(charactersIn: "` :\r"))
                .caseInsensitiveCompare(filename) == .orderedSame {
            code.removeSubrange(...lineEnd)
        }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```"), trimmed.hasSuffix("\n```"),
              let firstLine = trimmed.firstIndex(of: "\n") else { return code }
        let start = trimmed.index(after: firstLine)
        let end = trimmed.index(trimmed.endIndex, offsetBy: -4)
        guard start <= end else { return "" }
        return String(trimmed[start..<end])
    }

    static func safeFilename(_ suggestion: String) -> String {
        let name = suggestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100, !name.hasPrefix("."),
              !name.contains(where: { "/\\:".contains($0) || $0.isNewline }),
              name.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { return "programa.txt" }
        return name
    }
}

enum SourceTask: String, Identifiable {
    case create, edit
    var id: Self { self }
    var title: String { self == .create ? "Generar código" : "Editar archivo de texto" }

    static func requestedExtension(in instruction: String) -> String? {
        if let language = instruction.firstMatch(of: #/(?i)\ben +(Python|Rust|Swift|JavaScript|TypeScript|HTML)\b/#) {
            return ["python": "py", "rust": "rs", "swift": "swift", "javascript": "js",
                    "typescript": "ts", "html": "html"][language.1.lowercased()]
        }
        let extensionMention = instruction.firstMatch(of: #/(?i)\.(py|rs|swift|js|ts|html)\b/#)
            ?? instruction.firstMatch(of: #/(?i)\b(?:el |archivo )(py|rs|swift|js|ts|html)\b/#)
        return extensionMention.map { $0.1.lowercased() }
    }

    static func isFileRetry(_ instruction: String) -> Bool {
        let text = instruction.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let namesFile = text.range(of: #"\b(?:archivo|script)\b|\.(?:py|rs|swift|js|ts|html)\b"#,
                                   options: .regularExpression) != nil || requestedExtension(in: text) != nil
        let reportsMissing = text.range(of: #"\b(?:no (?:existe|aparece|esta(?: ahi)?|lo encuentro|se guardo)|falta)\b"#,
                                        options: .regularExpression) != nil
        let wantsFile = text.range(of: #"\b(?:quiero|necesito|dame|pasame|mandame|entregame|vuelve a guardar|recrea)\b"#,
                                   options: .regularExpression) != nil
        let repeats = recreatesFile(text)
        return (namesFile && (reportsMissing || wantsFile || repeats))
            || (repeats && requestedExtension(in: text) != nil)
    }

    static func recreatesFile(_ instruction: String) -> Bool {
        let text = instruction.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return text.range(of: #"\b(?:hazlo de nuevo|vuelve a (?:hacerlo|crearlo|generarlo)|rehazlo|general[oa] de nuevo)\b"#,
                          options: .regularExpression) != nil
    }

    static func requestsTkinter(in instruction: String) -> Bool {
        let text = instruction.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return text.range(of: #"\btkinter\b"#, options: .regularExpression) != nil
            && text.range(of: #"\b(?:sin|without|no uses|evita)\s+tkinter\b"#, options: .regularExpression) == nil
    }

    init?(prompt: String) {
        var text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^[¿¡]?(?:(?:puedes|podr[ií]as|quiero que|necesito que|por favor)[ ,]+)+"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
        if let combined = text.wholeMatch(of: #/(?is)(?:abre|abrir|abras|usa|uses|inicia|inicies) +.+? +y +(.+)/#) {
            text = String(combined.1)
        } else if let combined = text.wholeMatch(of: #/(?is)(?:con|en) +.+?, +(.+)/#) {
            text = String(combined.1)
        }
        if let correction = text.firstMatch(of: #/(?is)[.!;,]\s*(?:debes|tienes que|ahora)\s+(.+)$/#) {
            text = String(correction.1)
        }
        if text.range(of: #"^(?:crea|crear|crees|genera|generar|generes|haz|hazme|hacer|hagas|escribe|escr[ií]beme|escribir|escribas|programa|programar|desarrolla|desarrollar) +(?:(?:un|una|el) +)?(?:programa\b|script\b|c[oó]digo\b|aplicaci[oó]n\b|app\b|archivo\b|[\p{L}\p{N}_.-]+\.(?:py|swift|js|ts|sh|c|cpp|html|css|rs)\b)"#, options: [.regularExpression, .caseInsensitive]) != nil {
            self = .create
        } else if text.range(of: #"(?s)^(?:edita|editar|edites|modifica|modificar|modifiques|actualiza|actualizar|actualices|corrige|corregir|corrijas|cambia|cambiar|cambies) +.*(?:\b(?:archivo|documento|script)\b|\.[a-zA-Z0-9]{1,8}\b)"#, options: [.regularExpression, .caseInsensitive]) != nil {
            self = .edit
        } else {
            return nil
        }
    }
}

struct SourceDestination {
    let instruction: String
    var folder: String?
    var filename: String?

    init(prompt: String) {
        var request = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderClause = #/(?i)(?:,? +(?:adem[aá]s +)?)(?:(?:(?:gu[aá]rdalo|guardar(?:lo)?|ponlo|d[eé]jalo|col[oó]calo) +)?en +(?:una |la )?carpeta|crea +(?:una |la )?carpeta) +(?:que se (?:llame|nombre)|llamada|denominada|de nombre|con (?:el )?nombre|que lleve (?:el )?nombre) +(?:"([^"]+)"|«([^»]+)»|“([^”]+)”|([^,;\n]+?))(?=,|;| +y +(?:gu[aá]rdalo|guardar(?:lo)?|ponlo|d[eé]jalo)(?: +ah[íi]| +all[íi]| +en ella)?[.!]?$|[.!]?$)/#
        if let match = request.firstMatch(of: folderClause) {
            folder = String(match.1 ?? match.2 ?? match.3 ?? match.4 ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            request.replaceSubrange(match.range, with: "")
            request = request.replacingOccurrences(of: #"(?i) +y +(?:gu[aá]rdalo|guardar(?:lo)?|ponlo|d[eé]jalo) +(?:ah[íi]|all[íi]|en ella)[.!]?$"#,
                                                    with: "", options: .regularExpression)
        }
        let filenameClause = #/(?i)(?:^|,? +(?:adem[aá]s +)?)(?:gu[aá]rdalo(?: +t[uú])?|guardar(?:lo)?|n[oó]mbralo|guarda +(?:(?:el|este|ese) +)?(?:c[oó]digo|script|archivo|programa)) +como +(?:"([^"]+)"|«([^»]+)»|“([^”]+)”|`([^`]+)`|([\p{L}\p{N}_-]+(?:\.[\p{L}\p{N}_-]+)+))(?=$|[.!;, ]|\n)/#
        if let match = request.firstMatch(of: filenameClause) {
            filename = String(match.1 ?? match.2 ?? match.3 ?? match.4 ?? match.5 ?? "")
            request.replaceSubrange(match.range, with: "")
        }
        instruction = request.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;")))
    }

    func save(
        _ contents: String, named name: String, inside parent: URL,
        asset: (name: String, data: Data)? = nil
    ) throws -> URL {
        guard folder.map(Self.isValidComponent) != false, Self.isValidComponent(name) else {
            throw ChatError("Usa un nombre de carpeta y archivo sin rutas ni caracteres de control.")
        }
        let accessed = parent.startAccessingSecurityScopedResource()
        defer { if accessed { parent.stopAccessingSecurityScopedResource() } }
        let fileManager = FileManager.default
        let directory: URL
        if let folder {
            directory = parent.appending(path: folder, directoryHint: .isDirectory)
            do {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
            } catch {
                let values = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true else { throw error }
            }
        } else {
            directory = parent
        }
        let target = directory.appending(path: name)
        var addedAsset: URL?
        do {
            if let asset {
                guard Self.isValidComponent(asset.name), asset.name != name else {
                    throw ChatError("El archivo y la imagen necesitan nombres distintos.")
                }
                let assetURL = directory.appending(path: asset.name)
                try Self.writeNew(asset.data, to: assetURL)
                addedAsset = assetURL
            }
            try Self.writeNew(Data(contents.utf8), to: target)
        } catch {
            if let addedAsset { try? fileManager.removeItem(at: addedAsset) }
            throw error
        }
        return target
    }

    private static func writeNew(_ data: Data, to target: URL) throws {
        let directory = target.deletingLastPathComponent()
        let fileManager = FileManager.default
        let staging = directory.appending(path: ".torii-\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: staging) }
        try data.write(to: staging, options: .withoutOverwriting)
        do {
            try fileManager.moveItem(at: staging, to: target)
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            throw ChatError("Ya existe «\(target.lastPathComponent)» en «\(directory.lastPathComponent)». Elige otra ubicación o cambia el nombre en la orden.")
        }
    }

    static func isValidComponent(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 200 && !name.hasPrefix(".")
            && name.unicodeScalars.allSatisfy { scalar in
                !CharacterSet.controlCharacters.contains(scalar) && !"/\\:".unicodeScalars.contains(scalar)
            }
    }
}


struct ChatCodeFile {
    let filename: String
    let contents: String

    static func isSaveRequest(_ instruction: String) -> Bool {
        let text = instruction.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return text.range(of: #"^[¿¡]?\s*(?:por favor[, ]+)?(?:guardalo\b|guarda +(?:(?:tu|tu mismo) +)?(?:el |este |ese )?(?:codigo|script|archivo|programa)\b)"#,
                          options: .regularExpression) != nil
    }

    init?(answer: String) {
        // shortcut: save one complete fenced block, add a block chooser if replies need multiple files.
        let blocks = answer.matches(of: #/(?m)^[ \t]*```([a-zA-Z0-9_+-]*)[ \t]*\r?\n([\s\S]*?)^[ \t]*```[ \t]*\r?$/#)
        guard blocks.count == 1, let block = blocks.first,
              !block.2.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let tail = answer[block.range.upperBound...]
        let suggestion = tail.firstMatch(of: #/(?i)\bcomo\s+`([\p{L}\p{N}_. -]+\.[\p{L}\p{N}_-]+)`/#)
            .map { String($0.1) }
        let language = block.1.lowercased()
        let ext = ["python": "py", "py": "py", "javascript": "js", "js": "js", "typescript": "ts",
                   "ts": "ts", "swift": "swift", "rust": "rs", "rs": "rs", "html": "html", "css": "css",
                   "bash": "sh", "sh": "sh", "json": "json", "sql": "sql", "c": "c", "cpp": "cpp"][language] ?? "txt"
        filename = suggestion.flatMap { SourceDestination.isValidComponent($0) ? $0 : nil } ?? "programa.\(ext)"
        contents = String(block.2)
    }
}

enum SourceFolderPreference {
    static let key = "sourceOutputBookmark"

    static func bookmark(for folder: URL) throws -> Data {
        let accessed = folder.startAccessingSecurityScopedResource()
        defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
        return try folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    static func folder(from bookmark: Data) throws -> URL? {
        guard !bookmark.isEmpty else { return nil }
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else {
            throw ChatError("La carpeta de guardado cambió. Vuelve a elegirla en Código y archivos.")
        }
        return url
    }
}

enum PythonLaunchCommand {
    static let interpreter = ["/opt/homebrew/bin/python3.12", "/usr/local/bin/python3.12",
                              "/Library/Developer/CommandLineTools/usr/bin/python3",
                              "/Applications/Xcode.app/Contents/Developer/usr/bin/python3"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    static func forFile(_ file: URL) -> String {
        let path = file.path(percentEncoded: false).replacingOccurrences(of: "'", with: "'\\''")
        return "\(interpreter ?? "python3") '\(path)'"
    }
}

enum PythonSourceCheck {
    static func problem(in source: String, executable: String? = PythonLaunchCommand.interpreter,
                        image: String? = nil, interface: Bool = false, nativeTk: Bool = false,
                        revealOnClick: Bool = false, pulseText: Bool = false) throws -> String? {
        guard let executable else { throw ChatError("Torii necesita Python 3 para comprobar el archivo.") }
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "programa.py")
        try Data(source.utf8).write(to: file)
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let checker = Process()
        checker.executableURL = URL(filePath: executable)
        checker.arguments = ["-I", "-S", "-B", "-c", validator, image ?? "", interface ? "1" : "0",
                             nativeTk ? "1" : "0", revealOnClick ? "1" : "0", pulseText ? "1" : "0"]
        checker.standardInput = input
        let output = Pipe()
        checker.standardOutput = output
        checker.standardError = output
        try checker.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        checker.waitUntilExit()
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        let marker = "TORII_CHECK:"
        guard checker.terminationStatus == 0, let report = lines.last(where: { $0.hasPrefix(marker) }) else {
            let detail = lines.last.map { String($0.prefix(180)) } ?? "Estado \(checker.terminationStatus)."
            throw ChatError("Torii no pudo comprobar el archivo con Python 3. \(detail)")
        }
        let message = String(report.dropFirst(marker.count))
        return message.isEmpty ? nil : message
    }

    // shortcut: check syntax and the observable contracts we can inspect without running generated code.
    private static let validator = """
        import ast, importlib.util, importlib.machinery, re, sys, sysconfig

        def installed(name):
            return importlib.util.find_spec(name) is not None or importlib.machinery.PathFinder.find_spec(
                name, [sysconfig.get_path('purelib'), sysconfig.get_path('platlib')]
            ) is not None

        def check(source, image, interface, native_tk, reveal, pulse):
            try:
                compile(source, '<archivo>', 'exec')
                tree = ast.parse(source)
            except SyntaxError as error:
                return f'Sintaxis Python, línea {error.lineno}: {error.msg}.'
            except ValueError as error:
                return f'Código Python inválido: {error}.'

            imports = set()
            literals = []
            calls = []
            for node in ast.walk(tree):
                if isinstance(node, ast.Import):
                    imports.update(alias.name.split('.')[0] for alias in node.names)
                elif isinstance(node, ast.ImportFrom) and not node.level and node.module:
                    imports.add(node.module.split('.')[0])
                elif isinstance(node, ast.Constant) and isinstance(node.value, str):
                    literals.append(node.value)
                elif isinstance(node, ast.Call):
                    func = node.func
                    if isinstance(func, (ast.Attribute, ast.Name)):
                        calls.append((func.attr if isinstance(func, ast.Attribute) else func.id, node))

            if 'tkinter' in imports:
                if not native_tk and not installed('_tkinter'):
                    return 'El Python elegido en este Mac no tiene Tkinter. Si no se pidió Tkinter explícitamente, usa una interfaz local en el navegador con la biblioteca estándar, conservando los controles.'
                if re.search(r'\\b(?:tkinter\\.)?Image\\.open\\s*\\(', source) and 'PIL' not in imports:
                    return 'Image.open no pertenece a Tkinter. Para PNG o GIF usa tkinter.PhotoImage. No llames geometry sobre un Label.'
            if 'PIL' in imports and not installed('PIL'):
                return 'Pillow no está instalado. Usa la biblioteca estándar o declara el requisito si el usuario lo pidió explícitamente.'
            if interface and not (
                imports.intersection({'tkinter', 'PySide6', 'PyQt6', 'customtkinter', 'AppKit', 'wx', 'pygame', 'kivy'})
                or any('<button' in text.lower() or '<input' in text.lower() for text in literals)
            ):
                return 'Falta la interfaz con el botón solicitado. Entrega controles interactivos, con su acción; un bucle o mensajes de consola no cumplen.'
            if image and not any(image in text for text in literals):
                return f'El programa no referencia la imagen que guardará Torii: {image}. Usa ese nombre exacto y una ruta relativa a __file__.'
            if native_tk:
                methods = {name for name, _ in calls}
                if 'tkinter' not in imports or 'webbrowser' in imports:
                    return 'Usa tkinter para crear la ventana nativa; no uses navegador ni HTML.'
                if not {'Tk', 'mainloop'} <= methods:
                    return 'Crea la ventana Tk y llama a mainloop().'
                commands = [arg.value for name, node in calls if name in {'Button', 'configure', 'config'}
                            for arg in node.keywords if arg.arg == 'command'
                            and isinstance(arg.value, (ast.Name, ast.Attribute, ast.Lambda))]
                if interface and ('Button' not in methods or not commands):
                    return 'Añade un botón de Tkinter con command=nombre_de_funcion, sin ejecutar la función al construirlo.'
                if image and ('PhotoImage' not in methods or 'PIL' in imports):
                    return 'Carga el PNG adjunto con tkinter.PhotoImage; no hace falta Pillow.'
                if reveal and image and interface:
                    handlers = [cmd for cmd in commands if isinstance(cmd, ast.Lambda)]
                    callbacks = [node for cmd in commands for node in ast.walk(cmd) if isinstance(node, (ast.Name, ast.Attribute))]
                    names = {node.id if isinstance(node, ast.Name) else node.attr for node in callbacks}
                    handlers += [node for node in ast.walk(tree) if isinstance(node, ast.FunctionDef) and node.name in names]
                    if not any(isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute)
                               and node.func.attr in {'pack', 'grid', 'place', 'configure', 'config'}
                               for handler in handlers for node in ast.walk(handler)):
                        return 'Muestra los widgets dentro de la función del botón con pack o grid.'
                if pulse and ('after' not in methods or 'sleep' in methods or 'update' in methods or 'Font' not in methods):
                    return 'Anima el tamaño de tkinter.font.Font con root.after; no uses sleep ni update.'
            return ''

        result = check(sys.stdin.buffer.read().decode('utf-8'), sys.argv[1], *(arg == '1' for arg in sys.argv[2:]))
        print('TORII_CHECK:' + ' '.join(result.splitlines()))
        """
}

enum PythonBrowserSource {
    static let imageMarker = "TORII_IMAGE_DATA_URI"

    static func wrap(html response: String, image: String?, revealOnClick: Bool = false,
                     pulseText: Bool = false) throws -> String {
        guard let opening = response.range(of: "<!doctype html", options: .caseInsensitive),
              let closing = response.range(of: "</html>", options: [.caseInsensitive, .backwards]),
              opening.lowerBound < closing.lowerBound else {
            throw ChatError("Devuelve un documento HTML completo desde <!doctype html> hasta </html>.")
        }
        let html = String(response[opening.lowerBound..<closing.upperBound])
        guard html.localizedCaseInsensitiveContains("<button") else {
            throw ChatError("Falta un elemento button con la acción solicitada.")
        }
        guard image == nil || html.contains(imageMarker) else {
            throw ChatError("Usa \(imageMarker) como origen de la imagen adjunta.")
        }
        if revealOnClick {
            let panel = #"<section\s+id=["']result["']\s+hidden(?:\s|>)"#
            guard html.range(of: panel, options: .regularExpression) != nil,
                  html.range(of: #"\.hidden\s*=\s*false\b"#, options: .regularExpression) != nil else {
                throw ChatError("Pon lo que revela el botón dentro de <section id=\"result\" hidden> y usa .hidden = false al pulsarlo.")
            }
        }
        if pulseText {
            let style = #"\[data-torii-animated-text\]\s*\{[^}]*animation\s*:[^;}]*\binfinite\b"#
            guard html.range(of: style, options: .regularExpression) != nil,
                  html.localizedCaseInsensitiveContains("@keyframes"),
                  html.localizedCaseInsensitiveContains("scale("),
                  html.range(of: #"<(?:h[1-6]|p|span)\s+data-torii-animated-text(?:\s|>)"#,
                             options: .regularExpression) != nil else {
                throw ChatError("El texto debe tener data-torii-animated-text y su estilo debe usar una animación infinite con @keyframes y scale().")
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let page = String(decoding: try encoder.encode(html), as: UTF8.self)
        let asset = String(decoding: try encoder.encode(image), as: UTF8.self)
        return """
            import base64
            from pathlib import Path
            from tempfile import mkdtemp
            import webbrowser

            PAGE = \(page)
            IMAGE = \(image == nil ? "None" : asset)

            def main():
                page = PAGE
                if IMAGE is not None:
                    data = Path(__file__).with_name(IMAGE).read_bytes()
                    encoded = base64.b64encode(data).decode("ascii")
                    page = page.replace("\(imageMarker)", "data:image/jpeg;base64," + encoded)
                destination = Path(mkdtemp(prefix="torii-")) / "index.html"
                destination.write_text(page, encoding="utf-8")
                if not webbrowser.open(destination.as_uri()):
                    print(destination)

            if __name__ == "__main__":
                main()

            """
    }
}

enum PythonTkPhotoSource {
    // shortcut: use this layout for one reveal button and an animated caption, expand when other controls are needed.
    static func program(title: String, button: String, caption: String, image: String) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let values = try [title, button, caption, image].map { String(decoding: try encoder.encode($0), as: UTF8.self) }
        return """
            from math import ceil, sin
            from pathlib import Path
            import tkinter as tk
            from tkinter import font, ttk


            def main():
                root = tk.Tk()
                root.title(\(values[0]))
                root.minsize(460, 220)
                container = ttk.Frame(root, padding=(24, 24))
                container.pack(expand=True, fill="both")
                content = ttk.Frame(container)
                path = Path(__file__).with_name(\(values[3]))
                image = tk.PhotoImage(file=str(path), master=root)
                factor = max(1, ceil(max(image.width(), image.height()) / 360))
                if factor > 1:
                    image = image.subsample(factor)
                picture = ttk.Label(content, image=image)
                picture.pack(pady=(0, 14))
                headline = font.Font(root=root, family="Helvetica Neue", size=24, weight="bold")
                caption_box = ttk.Frame(content, height=58)
                caption_box.pack(fill="x")
                caption_box.pack_propagate(False)
                caption = ttk.Label(caption_box, text=\(values[2]), font=headline, anchor="center")
                caption.pack(expand=True, fill="both")

                def pulse(frame=0):
                    headline.configure(size=24 + round(6 * sin(frame / 9)))
                    root.after(35, pulse, frame + 1)

                def show():
                    content.pack(pady=(20, 0))
                    button.state(["disabled"])
                    pulse()

                button = ttk.Button(container, text=\(values[1]), command=show)
                button.pack()
                root.mainloop()


            if __name__ == "__main__":
                main()

            """
    }
}
