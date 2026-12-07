import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import Foundation

@MainActor
private final class TestInference: ChatInference {
    var fail = false
    var lastHistory: [ChatTurn] = []

    func status() -> ModelStatus {
        ModelStatus(text: "Prueba", isReady: true, acceptsImages: true)
    }

    func localContext(history: [ChatTurn], draft: ChatTurn?) async throws -> ContextUsage {
        ContextUsage(tokens: 100 + (draft?.prompt.count ?? 0), limit: 4000)
    }

    func generate(
        history: [ChatTurn], turn: ChatTurn, onSnapshot: (String) -> Void
    ) async throws -> ChatReply {
        lastHistory = history
        onSnapshot("Parcial")
        try await Task.sleep(for: .milliseconds(50))
        if fail { throw ChatError("Fallo de prueba") }
        return ChatReply(text: "Respuesta", context: ContextUsage(tokens: 128, limit: 4096))
    }
}

@main
struct Smoke {
    @MainActor
    static func main() async throws {
        let previousModel = UserDefaults.standard.data(forKey: "selectedInferenceModel")
        UserDefaults.standard.removeObject(forKey: "selectedInferenceModel")
        defer { UserDefaults.standard.set(previousModel, forKey: "selectedInferenceModel") }
        let directory = URL.temporaryDirectory.appending(path: "BrumaSmoke-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = ChatArchive(directory: directory)
        let modelFixture = directory.appending(path: "MLX de prueba")
        let importedRoot = directory.appending(path: "Importados")
        try FileManager.default.createDirectory(at: modelFixture, withIntermediateDirectories: true)
        try Data(#"{"model_type":"qwen3_5"}"#.utf8).write(to: modelFixture.appending(path: "config.json"))
        try Data(#"{"weight_map":{"example":"model.safetensors"}}"#.utf8).write(
            to: modelFixture.appending(path: "model.safetensors.index.json"))
        do {
            _ = try LocalModel.importFolder(modelFixture, into: importedRoot)
            preconditionFailure("Se importó una carpeta sin pesos.")
        } catch is ChatError {}
        try Data("pesos".utf8).write(to: modelFixture.appending(path: "model.safetensors"))
        try Data("archivo ajeno al modelo".utf8).write(to: modelFixture.appending(path: "extra.py"))
        let imported = try LocalModel.importFolder(modelFixture, into: importedRoot)
        let importID = try require(imported.importID, "Sin identificador de importación")
        let copied = importedRoot.appending(path: "Imports/\(importID.uuidString)/weights")
        let copiedNames = try FileManager.default.contentsOfDirectory(atPath: copied.path)
        precondition(Set(copiedNames) == ["config.json", "model.safetensors.index.json", "model.safetensors"])
        let encodedImport = try JSONEncoder().encode(ChatModel.local(imported))
        let decodedImport = try JSONDecoder().decode(ChatModel.self, from: encodedImport)
        precondition(decodedImport == .local(imported) && decodedImport.usesBundledMLX)
        let test = TestInference()
        let state = ChatState(archive: archive, inference: test)
        let id = try require(state.selected?.id, "Sin chat inicial")
        let previousCatalog = UserDefaults.standard.data(forKey: "localInferenceModels")
        defer { UserDefaults.standard.set(previousCatalog, forKey: "localInferenceModels") }
        let duplicate = try LocalModel.importFolder(modelFixture, into: importedRoot)
        try state.addLocalModel(imported)
        try state.addLocalModel(duplicate)
        state.selectModel(.local(imported), in: id)
        precondition(state.selectedModel == .local(imported))
        try state.removeLocalModel(imported, from: importedRoot)
        precondition(state.selectedModel == .system && !state.localModels.contains(imported))
        precondition(!FileManager.default.fileExists(atPath: copied.path) && state.localModels.contains(duplicate))
        precondition(FileManager.default.fileExists(atPath: modelFixture.appending(path: "model.safetensors").path))
        let reloadedCatalog = ChatState(archive: archive, inference: test)
        precondition(!reloadedCatalog.localModels.contains(imported) && reloadedCatalog.selectedModel == .system)


        let textFile = directory.appending(path: "apuntes.txt")
        try "El devanado de campo está en paralelo.".write(to: textFile, atomically: true, encoding: .utf8)
        await state.attachDocument(.success(textFile), to: id)
        precondition(state.drafts[id]?.document?.excerpt == "El devanado de campo está en paralelo.")
        let document = try require(state.drafts[id]?.document, "Sin adjunto de texto")
        let archivedDocument = try JSONDecoder().decode(ChatTurn.self, from: JSONEncoder().encode(ChatTurn(prompt: "Resume", image: nil, document: document)))
        precondition(archivedDocument.document == document)
        state.drafts[id] = nil
        try String(repeating: "a", count: 6000).write(to: textFile, atomically: true, encoding: .utf8)
        let excerpt = try ChatDocument.read(textFile)
        precondition(excerpt.truncated && excerpt.excerpt.count == ChatDocument.characterLimit)
        try Data([0, 1, 2]).write(to: textFile)
        precondition((try? ChatDocument.read(textFile)) == nil)
        let pdfFile = directory.appending(path: "apuntes.pdf")
        var mediaBox = CGRect(x: 0, y: 0, width: 300, height: 200)
        let pdf = try require(CGContext(pdfFile as CFURL, mediaBox: &mediaBox, nil), "No se pudo crear el PDF de prueba")
        pdf.beginPDFPage(nil)
        pdf.textPosition = CGPoint(x: 20, y: 140)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Campo de motor CC")), pdf)
        pdf.endPDFPage()
        pdf.closePDF()
        let pdfExcerpt = try ChatDocument.read(pdfFile)
        precondition(pdfExcerpt.excerpt.contains("Página 1") && pdfExcerpt.excerpt.contains("Campo de motor CC"))

        precondition(DesktopIntent(text: "¿Puedes tomar una captura de pantalla de mi escritorio?") == .capture(screen: true))
        precondition(DesktopIntent(text: "Toma una captura de Safari") == .capture(screen: false))
        precondition(DesktopIntent(text: "Que ves en mi pantalla?") == .capture(screen: true))
        precondition(DesktopIntent(text: "Abre Calculadora") == .openApp("Calculadora"))
        precondition(DesktopIntent(text: "abri la terminal por favor") == .openApp("la terminal"))
        precondition(DesktopIntent(text: "¿Me podés abrir la Terminal?") == .openApp("la Terminal"))
        precondition(DesktopApp.resolve("la terminal")?.url == DesktopApp.resolve("Terminal")?.url)
        precondition(DesktopApp.resolve("Terminal") != nil)
        precondition(FastfetchQuery.matches("abrite una terminal ejecuta el comando fastfetch y devuelveme una foto de lo que obtengas"))
        precondition(FastfetchQuery.matches("Abre Terminal y ejecuta fastfetch."))
        precondition(!FastfetchQuery.matches("Abre Terminal y ejecuta fastfetch --config archivo.jsonc"))
        precondition(!FastfetchQuery.matches("Abre Terminal y ejecuta fastfetch; echo hola"))
        precondition(!FastfetchQuery.matches("¿Qué hace fastfetch?"))
        let quoted = """
        mkdir -p ~/Modelos/Bonsai
        cd ~/Modelos/Bonsai
        printf '%s\\n' "hola"
        """
        let recentCommands = ChatTurn(prompt: "¿Qué pasos sigo?", image: nil, answer: "```bash\n\(quoted)\n```")
        let failedOpen = ChatTurn(prompt: "Abre Terminal", image: nil, answer: "Abrí Terminal.")
        let recovered = try require(
            TerminalCommand.requested(in: "pero no ejecutaste los comandos", after: [recentCommands, failedOpen]),
            "Sin comandos recuperados"
        )
        precondition(recovered.text == quoted && recovered.shell == "bash")
        let directCommand = try TerminalCommand.requested(in: "Ejecuta estos comandos en Terminal:\n\(quoted)", after: [])
        precondition(directCommand?.text == quoted && directCommand?.shell == "zsh")
        let politeInline = try TerminalCommand.requested(in: "ejecuta estos comandos por favor: \(quoted)", after: [])
        let politeBlock = try TerminalCommand.requested(in: "Ejecuta esto, por favor:\n\(quoted)", after: [])
        let politeReference = try TerminalCommand.requested(in: "ejecuta estos comandos por favor:", after: [recentCommands])
        let literalCourtesy = try TerminalCommand.requested(in: "ejecuta esto:\nprintf 'por favor:'", after: [])
        precondition(politeInline?.text == quoted && politeBlock?.text == quoted && politeReference?.text == quoted)
        precondition(literalCourtesy?.text == "printf 'por favor:'")
        let pastedRequest = ChatTurn(prompt: "ejecuta esto en la terminal:\n\(quoted)", image: nil, answer: "Abrí Terminal.")
        let pasted = try TerminalCommand.requested(in: pastedRequest.prompt, after: [])
        let retried = try TerminalCommand.requested(in: "pero no ejecutaste los comandos", after: [pastedRequest])
        precondition(pasted?.text == quoted && retried == pasted)
        let shortRequest = "ejecuta esto \n\(quoted)"
        let shortCommand = try TerminalCommand.requested(in: shortRequest, after: [])
        precondition(shortCommand?.text == quoted)
        let launchOnly = ChatTurn(prompt: "abre una terminal", image: nil, answer: "Abrí «Terminal».", isDesktopAction: true)
        let colonRequest = "ejecuta: \(quoted)"
        let colonCommand = try TerminalCommand.requested(in: colonRequest, after: [launchOnly])
        let wrongLaunch = ChatTurn(prompt: colonRequest, image: nil, answer: "Abrí «Terminal».", isDesktopAction: true)
        let confirmedRetry = try TerminalCommand.requested(in: "si, ejecutalo", after: [launchOnly, wrongLaunch])
        let customCommand = try TerminalCommand.requested(in: "corre:\nmi_herramienta --version", after: [])
        precondition(colonCommand?.text == quoted && confirmedRetry == colonCommand)
        precondition(customCommand?.text == "mi_herramienta --version")
        precondition(TerminalCommand.statusAnswer(to: "¿Ya lo ejecutaste?", after: [launchOnly, wrongLaunch])?.contains("no se enviaron") == true)
        let invented = ChatTurn(prompt: shortRequest, image: nil, answer: TerminalCommand.submittedMessage, answeredBy: .qwen)
        let unverified = TerminalCommand.statusAnswer(to: "¿En dónde lo ejecutaste?", after: [invented])
        precondition(unverified?.contains("no hay una acción de Terminal registrada") == true)
        let verified = ChatTurn(prompt: shortRequest, image: nil, answer: TerminalCommand.submittedMessage, isDesktopAction: true)
        let received = TerminalCommand.statusAnswer(to: "¿En dónde lo ejecutaste?", after: [verified])
        precondition(received?.contains("todavía no tiene confirmación de que terminaron") == true)
        let instructionsOnly = try TerminalCommand.requested(in: "¿Cómo ejecuto los comandos en Terminal?", after: [recentCommands])
        precondition(instructionsOnly == nil)
        let receipt = recovered.event().paramDescriptor(forKeyword: 0x2d2d2d2d)?.stringValue
        let encodedCommand = Data(("cd -- \"$HOME\"\n" + quoted).utf8).base64EncodedString()
        precondition(receipt?.contains(encodedCommand) == true)
        let target = NSAppleEventDescriptor(string: "pestaña de prueba")
        precondition(recovered.event(in: target).paramDescriptor(forKeyword: 0x6b66696c)?.stringValue == target.stringValue)
        precondition(DesktopApp.resolve("una terminal")?.url == DesktopApp.resolve("Terminal")?.url)
        let versionQuestion = "como consulo mi version de mac OS en la terminal?"
        let versionFollowUp = "abre una terminal y ejecutalo"
        precondition(MacVersionQuery.asksForInstructions(versionQuestion))
        precondition(!MacVersionQuery.asksForInstructions("¿Cómo consulto la versión de macOS en la terminal y la actualizo?"))
        precondition(MacVersionQuery.requestsExecution(versionFollowUp, previousPrompt: versionQuestion))
        precondition(!MacVersionQuery.requestsExecution(versionFollowUp, previousPrompt: "Explícame cómo abro un archivo"))
        precondition(!MacVersionQuery.requestsExecution("abre Terminal y ejecuta sw_vers -productVersion && echo hola", previousPrompt: versionQuestion))
        let systemVersion = try MacVersionQuery.read()
        let os = ProcessInfo.processInfo.operatingSystemVersion
        precondition(systemVersion == "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)" ||
                     (os.patchVersion == 0 && systemVersion == "\(os.majorVersion).\(os.minorVersion)"))
        precondition(DesktopIntent(text: "Hay una aplicación llamada Moon, ¿la ves?") == .findApp("Moon"))
        precondition(DesktopIntent(text: "¿Ves la app «Moon»?") == .findApp("Moon"))
        precondition(DesktopIntent(text: "Abre Moon") == .openApp("Moon"))
        precondition(DesktopIntent(text: "Hola Torii, abre moon y dime que ves en el canvas") ==
                     .useApp(app: "moon", instruction: "dime que ves en el canvas"))
        precondition(DesktopIntent(text: "interesante, abre Moon, ya está instalado en esta MAc") == .openApp("Moon"))
        precondition(DesktopIntent(text: "Perfecto, abre Calculadora, la tengo instalada aquí") == .openApp("Calculadora"))
        precondition(DesktopIntent(text: "Interesante, no abras Moon, ya está instalado") == nil)
        precondition(DesktopIntent(text: "Perfecto, ¿cómo abro Moon?") == nil)
        precondition(DesktopIntent(text: "Perfecto, ¿podrías abrir Moon?") == .openApp("Moon"))
        precondition(DesktopIntent(text: "Interesante, ¿ves la app Moon?") == .findApp("Moon"))
        precondition(DesktopIntent(text: "Abre Moon, borra el circuito") == .useApp(app: "Moon", instruction: "borra el circuito"))
        precondition(DesktopIntent(text: "¿Qué es un transistor?") == nil)
        precondition((try? DesktopApp.selected(at: textFile)) == nil)
        precondition(DesktopIntent(text: "No abras Terminal") == nil)
        precondition(SpotifyRequest.isMentioned(in: "¿Me enseñas mi Wrapped?"))
        precondition(!SpotifyRequest.isMentioned(in: "Una palabra: unwrapped"))
        precondition(DesktopIntent(text: "No pongas Kanye West en Spotify") == nil)
        precondition(SpotifyRequest.searchURL(for: "Beyoncé & Jay-Z")?.absoluteString == "spotify:search:Beyonc%C3%A9%20%26%20Jay-Z")
        precondition(DesktopIntent(text: "Por favor, abre la app «Notas».") == .openApp("Notas"))
        precondition(DesktopIntent(text: "Explícame cómo abrir una app") == nil)
        precondition(DesktopIntent(text: "Abre /tmp/archivo") == nil)
        precondition(DesktopIntent(text: "Busca momos chidos en Safari") == .search(query: "momos chidos", browser: "Safari", site: .google))
        precondition(DesktopIntent(text: "¿Podrías buscar C++ & Swift en Safari?") == .search(query: "C++ & Swift", browser: "Safari", site: .google))
        precondition(DesktopIntent(text: "Explícame cómo buscar en Safari") == nil)
        let search = try require(SearchSite.google.url(for: "C++ & Swift"), "Búsqueda sin URL")
        precondition(search.host == "www.google.com" && search.absoluteString.contains("%2B%2B"))
        precondition(URLComponents(url: search, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "C++ & Swift")
        precondition(DesktopIntent(text: "Abre zen y busca entre nodos en youtube") ==
                     .search(query: "entre nodos", browser: "zen", site: .youtube))
        let university = "Abre safari y abre la pagina de la universidad mariano galvez"
        precondition(DesktopIntent(text: university) ==
                     .openPage(app: "safari", destination: "la universidad mariano galvez"))
        for (command, target) in [
            ("Abre Safari en la página de la Mariano Gálvez", "la Mariano Gálvez"),
            ("Abre en Safari la página de la Mariano Gálvez", "la Mariano Gálvez"),
            ("Abre la página de la Mariano Gálvez en Safari", "la Mariano Gálvez"),
            ("Abre Safari en https://umg.edu.gt/", "https://umg.edu.gt/")
        ] {
            precondition(DesktopIntent(text: command) == .openPage(app: "Safari", destination: target))
            precondition(WebDestination.url(for: target)?.host == "umg.edu.gt")
        }
        precondition(DesktopApp.resolve("Safari.app") != nil)
        precondition(DesktopApp.indexedAppURLs(named: "Torii Smoke App Inexistente").isEmpty)
        precondition(WebDestination.url(for: "Universidad Mariano Gálvez")?.host == "umg.edu.gt")
        precondition(WebDestination.url(for: "example.org/a")?.absoluteString == "https://example.org/a")
        precondition(WebDestination.explicitURL("https://example.org@otro.org") == nil)
        precondition(WebDestination.explicitURL("file:///tmp/archivo") == nil)
        precondition(DesktopIntent(text: "Abre Firefox y busca mapas antiguos en YouTube") ==
                     .search(query: "mapas antiguos", browser: "Firefox", site: .youtube))
        precondition(DesktopIntent(text: "Con Vista Previa, abre el archivo horario.pdf") ==
                     .openDocument(app: "Vista Previa", name: "horario.pdf"))
        precondition(DesktopIntent(text: "Abre Notas para ejecutar el atajo «Abrir agenda»") ==
                     .runShortcut(app: "Notas", name: "Abrir agenda"))
        precondition(DesktopIntent(text: "Abre Notas y crea una nota") ==
                     .useApp(app: "Notas", instruction: "crea una nota"))
        precondition(shortcutURL(named: "A & B")?.absoluteString == "shortcuts://run-shortcut?name=A%20%26%20B")
        let videoSearch = try require(SearchSite.youtube.url(for: "entre nodos"), "YouTube sin URL")
        precondition(videoSearch.host == "www.youtube.com" && videoSearch.path == "/results")
        precondition(URLComponents(url: videoSearch, resolvingAgainstBaseURL: false)?.queryItems ==
                     [URLQueryItem(name: "search_query", value: "entre nodos")])
        let order = "Busca momos chidos en Safari"
        let actionArchive = ChatArchive(directory: directory.appending(path: "actions"))
        let actionState = ChatState(archive: actionArchive, inference: test)
        let actionID = try require(actionState.selected?.id, "Sin chat para la acción")
        actionState.drafts[actionID] = .init(text: order)
        await actionState.performDesktopAction(in: actionID, original: order) {
            let pending = try? actionArchive.load().first?.turns.last
            precondition(pending?.prompt == order && pending?.isDesktopAction == true && pending?.answer == nil)
            return "Búsqueda abierta"
        }
        let action = try require(actionArchive.load().first?.turns.last, "La acción se perdió al reabrir")
        precondition(action.prompt == order && action.answer == "Búsqueda abierta")
        precondition(actionState.drafts[actionID] == nil)
        precondition(DesktopApp.resolve("Torii Smoke App Inexistente") == nil)
        let hex = try require(AccentRGB(" #12a88e "), "Hex inválido")
        precondition(hex.hex == "#12A88E" && AccentRGB("#12GG8E") == nil)
        let hsv = hex.hsv
        precondition(AccentRGB(hue: hsv.hue, saturation: hsv.saturation, brightness: hsv.brightness) == hex)

        precondition(SourceTask(prompt: "¿Puedes crear un programa en Python?") == .create)
        precondition(SourceTask(prompt: "Hazme un programa sencillo") == .create)
        precondition(SourceTask(prompt: "Con TextEdit, modifica el archivo ejemplo.txt") == .edit)
        precondition(SourceTask(prompt: "Para qué sirve este programa") == nil)
        precondition(SourceSnapshot.safeFilename("../secreto.txt") == "programa.txt")
        precondition(SourceSnapshot.safeFilename("hola.py") == "hola.py")
        precondition(SourceSnapshot.cleanProposal("hola.py\nprint(1)", filename: "hola.py") == "print(1)")
        precondition(SourceSnapshot.cleanProposal("```python\nprint(1)\n```", filename: "hola.py") == "print(1)")
        precondition(SourceSnapshot.cleanProposal("```\n```", filename: "hola.py").isEmpty)
        let scratch = directory.appending(path: "edicion.txt")
        try Data("versión inicial".utf8).write(to: scratch)
        let firstSnapshot = try SourceSnapshot(url: scratch)
        precondition(firstSnapshot.literalRevision(for: "Edita el archivo. Cambia «versión inicial» por «versión final».") == "versión final")
        precondition(firstSnapshot.literalRevision(for: "Cambia contenido ausente por otra cosa.") == nil)
        try firstSnapshot.validateUnchanged(at: scratch)
        try Data("texto editado".utf8).write(to: scratch, options: .atomic)
        let secondSnapshot = try SourceSnapshot(url: scratch)
        precondition(secondSnapshot.text == "texto editado")
        do {
            try firstSnapshot.validateUnchanged(at: scratch)
            preconditionFailure("Aplicó un cambio sobre una versión obsoleta")
        } catch let error as ChatError {
            precondition(error.localizedDescription.contains("cambió"))
        }
        let unchanged = try SourceSnapshot(url: scratch)
        precondition(unchanged.text == "texto editado")

        let pascal = SourceDestination(prompt: "Haz un programa en python que genere el triangulo de pascal para una entrada de un numero especifico, ademas guardalo en una carpeta que se llame samy gran hueco")
        precondition(pascal.folder == "samy gran hueco" && pascal.instruction.hasSuffix("numero especifico"))
        let named = SourceDestination(prompt: "Crea un programa. Guárdalo como pascal.py en una carpeta llamada «Mis programas».")
        precondition(named.folder == "Mis programas" && named.filename == "pascal.py")
        let trailing = SourceDestination(prompt: "Crea un script, crea una carpeta de nombre Ejercicios y guárdalo ahí.")
        precondition(trailing.folder == "Ejercicios" && trailing.instruction == "Crea un script")
        precondition(!SourceDestination.isValidComponent("../salir"))
        let file = try pascal.save("print(1)", named: "pascal.py", inside: directory)
        precondition(file.deletingLastPathComponent().lastPathComponent == "samy gran hueco")
        do {
            _ = try pascal.save("no sobrescribir", named: "pascal.py", inside: directory)
            preconditionFailure("Sobrescribió un archivo existente")
        } catch let error as ChatError {
            precondition(error.localizedDescription.contains("Ya existe"))
        }
        let contents = try String(contentsOf: file, encoding: .utf8)
        precondition(contents == "print(1)")
        _ = try pascal.save("print(2)", named: "otra.py", inside: directory)

        let fileURL = URL(filePath: "/tmp/Mis programas/niñez #1.py")
        let legacy = ChatTurn(prompt: "Guardar", image: nil,
                              answer: "Guardé «niñez #1.py» en /tmp/Mis programas/.", isDesktopAction: true)
        precondition(legacy.savedFileLocation?.path(percentEncoded: false) == fileURL.path(percentEncoded: false))
        let summaryOnly = ChatTurn(prompt: "Guardar", image: nil, answer: "Guardé «archivo.py».", isDesktopAction: true)
        precondition(summaryOnly.savedFileLocation == nil)
        let modelOutput = ChatTurn(prompt: "Guardar", image: nil, answer: legacy.answer)
        precondition(modelOutput.savedFileLocation == nil)
        await actionState.performDesktopAction(in: actionID, original: "Guarda el archivo", savedFileURL: fileURL) {
            "Guardado"
        }
        let storedFile = try require(actionArchive.load().first?.turns.last, "Archivo sin historial")
        precondition(storedFile.savedFileLocation == fileURL)

        let noSubfolder = SourceDestination(prompt: "Crea un programa")
        let folderOrder = try require(FileCreation.parse("Crea una carpeta roja en el escritorio que se llame Prueba"), "Falta la orden de carpeta")
        precondition(folderOrder.folder && folderOrder.directory == .desktopDirectory && folderOrder.name == "Prueba")
        precondition(folderOrder.color == .red)
        let createdFolder = try folderOrder.create(in: directory, tagNames: ["", "Gris", "Verde", "Morado", "Azul", "Amarillo", "Rojo", "Naranja"])
        precondition(createdFolder.url.hasDirectoryPath && createdFolder.colorApplied)
        let label = try createdFolder.url.resourceValues(forKeys: [.labelNumberKey]).labelNumber
        precondition(label == 6)
        let notes = try require(FileCreation.parse("Crea un archivo notas.txt con el texto «Hola»"), "Falta la orden de archivo")
        let noteURL = try notes.create(in: createdFolder.url, tagNames: []).url
        let note = try String(contentsOf: noteURL, encoding: .utf8)
        precondition(note == "Hola")
        do {
            _ = try notes.create(in: createdFolder.url, tagNames: [])
            preconditionFailure("Sobrescribió un archivo existente")
        } catch {}
        precondition(FileCreation.isRequest("Crea una carpeta de color magenta llamada Carpeta"))
        precondition(!FileCreation.isRequest("Crea un archivo en Python que genere un PDF"))
        let direct = try noSubfolder.save("print(3)", named: "directo.py", inside: directory)
        precondition(direct.deletingLastPathComponent().path == directory.path)
        let emptyPreference = try SourceFolderPreference.folder(from: Data())
        precondition(emptyPreference == nil)
        let pythonPath = URL(filePath: "/tmp/Mis programas/d'Artagnan.py")
        precondition(PythonLaunchCommand.forFile(pythonPath) ==
                     "\(PythonLaunchCommand.interpreter ?? "python3") " + #"'/tmp/Mis programas/d'\''Artagnan.py'"#)
        precondition(SourceTask(prompt: "Eso quedó mal, debes Hacer un programa en Python con una UI y un botón.") == .create)
        let syntaxIssue = try PythonSourceCheck.problem(in: "if True print(1)")
        precondition(syntaxIssue?.contains("Sintaxis Python") == true)
        let consoleOnly = try PythonSourceCheck.problem(in: "print('Starting simulation')", image: nil, interface: true)
        precondition(consoleOnly?.contains("Falta la interfaz") == true)
        let wrongImage = try PythonSourceCheck.problem(in: "html = '<button>Mostrar</button>'", image: "adjunto.jpg", interface: true)
        precondition(wrongImage?.contains("adjunto.jpg") == true)
        let valid = try PythonSourceCheck.problem(in: "html = '<button>Mostrar</button> adjunto.jpg'\nraise RuntimeError()", image: "adjunto.jpg", interface: true)
        precondition(valid == nil, "El programa comprobado nunca debe ejecutarse")
        precondition(SourceTask.requestsTkinter(in: "Usa Tkinter"))
        precondition(!SourceTask.requestsTkinter(in: "Sin tkinter"))
        let tkSource = """
            import tkinter as tk
            from tkinter import font, ttk
            from pathlib import Path
            root = tk.Tk()
            image = tk.PhotoImage(file=str(Path(__file__).with_name("adjunto.png")))
            title = font.Font(size=22)
            picture = ttk.Label(root, image=image)
            def pulse():
                title.configure(size=26)
                root.after(50, pulse)
            def show():
                picture.pack()
                pulse()
            ttk.Button(root, command=show).pack()
            root.mainloop()
            """
        let tkIssue = try PythonSourceCheck.problem(in: tkSource, image: "adjunto.png", interface: true,
                                                   nativeTk: true, revealOnClick: true, pulseText: true)
        precondition(tkIssue == nil)
        let blockingTk = try PythonSourceCheck.problem(in: tkSource.replacingOccurrences(of: "root.after(50, pulse)", with: "time.sleep(1)"),
                                                       image: "adjunto.png", interface: true, nativeTk: true, pulseText: true)
        precondition(blockingTk?.contains("root.after") == true)
        let photoSource = try PythonTkPhotoSource.program(title: "Una \"ventana\"", button: "Mostrar",
                                                         caption: "Charlie Klank", image: "adjunto.png")
        let photoIssue = try PythonSourceCheck.problem(in: photoSource, image: "adjunto.png", interface: true,
                                                      nativeTk: true, revealOnClick: true, pulseText: true)
        precondition(photoIssue == nil)
        let browserSource = try PythonBrowserSource.wrap(
            html: #"<!doctype html><html><button onclick="show()">Mostrar</button><img src="TORII_IMAGE_DATA_URI"></html>"#,
            image: "adjunto.jpg")
        let browserIssue = try PythonSourceCheck.problem(in: browserSource, image: "adjunto.jpg", interface: true)
        precondition(browserIssue == nil)
        precondition((try? PythonBrowserSource.wrap(html: "<button>Mostrar</button>", image: nil)) == nil)
        let revealHTML = #"""
            <!doctype html><html>
            <style>[data-torii-animated-text] { animation: pulse 1s infinite alternate; }
            @keyframes pulse { from { transform: scale(0.8) } to { transform: scale(1.2) } }</style>
            <button onclick="document.getElementById('result').hidden = false">Mostrar</button>
            <section id="result" hidden><h1 data-torii-animated-text>Texto</h1></section>
            </html>
            """#
        _ = try PythonBrowserSource.wrap(html: revealHTML, image: nil, revealOnClick: true, pulseText: true)
        precondition((try? PythonBrowserSource.wrap(html: revealHTML.replacingOccurrences(of: "infinite", with: "1"),
                                                   image: nil, revealOnClick: true, pulseText: true)) == nil)
        precondition((try? PythonBrowserSource.wrap(html: revealHTML.replacingOccurrences(of: "result\" hidden", with: "result\""),
                                                   image: nil, revealOnClick: true, pulseText: true)) == nil)

        let uniqueAsset = Data([1, 2, 3])
        let withAsset = try noSubfolder.save("print(3)", named: "con-imagen.py", inside: directory,
                                             asset: ("imagen.jpg", uniqueAsset))
        let storedAsset = try Data(contentsOf: withAsset.deletingLastPathComponent().appending(path: "imagen.jpg"))
        precondition(storedAsset == uniqueAsset)
        do {
            _ = try noSubfolder.save("otro", named: "con-imagen.py", inside: directory,
                                     asset: ("sin-archivo.jpg", uniqueAsset))
            preconditionFailure("Sobrescribió archivo y recurso")
        } catch is ChatError {
            precondition(!FileManager.default.fileExists(atPath: directory.appending(path: "sin-archivo.jpg").path))
        }
        precondition(SourceTask.requestedExtension(in: "Edita el archivo que acabas de crear, hazlo en Python") == "py")
        let sourceID = try require(actionState.beginSourceWork(in: actionID, prompt: "Crea un script", image: nil),
                                   "No se registró la tarea")
        precondition(actionState.drafts[actionID] == nil)
        let latest = URL(filePath: "/tmp/Carpeta/app.rs")
        actionState.finishSourceWork(in: actionID, turnID: sourceID, file: latest, bookmark: Data([4]))
        let reopenedResults = try require(actionArchive.load().first, "Falta el historial de resultados")
        precondition(reopenedResults.sourceResult(for: "Edita el archivo que acabas de crear, hazlo en Python")?.savedFileLocation == latest)
        precondition(reopenedResults.sourceResult(for: "Edita app.rs")?.savedFileBookmark == Data([4]))
        precondition(reopenedResults.sourceRetry(for: "Hazlo de nuevo en Python")?.reference.savedFileLocation == latest)
        var retryHistory = reopenedResults
        retryHistory.turns.append(ChatTurn(prompt: "hazlo de nuevo en python", image: nil,
                                           answer: "Guardé «app.py» en /tmp/Carpeta/."))
        for followUp in ["no esta ahi el archivo, solo el rs", "ese archivo no existe",
                         "si pero el py no está", "pero yo quiero el .py", "no el código, quiero el archivo"] {
            let retry = try require(retryHistory.sourceRetry(for: followUp), "Cayó a chat: \(followUp)")
            precondition(retry.reference.savedFileLocation == latest && retry.fileExtension == "py")
        }
        precondition(retryHistory.turns.last?.reportedFileLocation?.lastPathComponent == "app.py")
        precondition(retryHistory.savedResults.count == reopenedResults.savedResults.count)
        precondition(retryHistory.sourceRetry(for: "Explícame el código en Python") == nil)
        var translated = retryHistory
        let translatedFile = latest.deletingPathExtension().appendingPathExtension("py")
        translated.turns.append(ChatTurn(prompt: "Hazlo de nuevo en Python", image: nil,
                                         isDesktopAction: true, savedFileURL: translatedFile))
        let translatedResult = try require(translated.savedResults.first, "Falta el resultado de Python")
        precondition(translated.sourceOrigin(for: translatedResult)?.prompt == "Crea un script")
        precondition(SourceTask.recreatesFile("Hazlo de nuevo en Python"))
        precondition(!SourceTask.recreatesFile("El archivo no existe"))
        let code = "def saludo():\n    print('Hola')\n"
        var saveChat = Conversation(turns: [
            ChatTurn(prompt: "Dame un ejemplo", image: nil, answer: "```python\n\(code)```\nGuarda este código como `app.py`."),
            ChatTurn(prompt: "guardalo tu", image: nil, answer: "Guardé «app.py» en /tmp/Ejemplo/.")
        ])
        precondition(ChatCodeFile.isSaveRequest("¿Guárdalo tú?"))
        precondition(!ChatCodeFile.isSaveRequest("¿Cómo guardo este código?"))
        precondition(!ChatCodeFile.isSaveRequest("Guarda la ventana"))
        let fileFromChat = try require(saveChat.recentCodeFile, "Perdió el código tras el guardado no confirmado")
        precondition(fileFromChat.filename == "app.py" && fileFromChat.contents == code)
        let savePrompt = SourceDestination(prompt: "Guarda este código como `mi app.py`")
        let savedCode = try savePrompt.save(fileFromChat.contents, named: savePrompt.filename ?? fileFromChat.filename, inside: directory)
        precondition(savedCode.lastPathComponent == "mi app.py")
        let savedContents = try String(contentsOf: savedCode, encoding: .utf8)
        precondition(savedContents == code)
        precondition(ChatCodeFile(answer: "```python\nprint(1)\n```\n```python\nprint(2)\n```") == nil)
        saveChat.turns.append(ChatTurn(prompt: "¿Qué hora es?", image: nil, answer: "Las tres."))
        precondition(saveChat.recentCodeFile == nil)

        let oldID = UUID()
        let oldJSON = """
        {"id":"\(oldID)","updated":0,"model":"system","turns":[]}
        """
        let old = try JSONDecoder().decode(Conversation.self, from: Data(oldJSON.utf8))
        precondition(old.id == oldID && old.projectID == nil)
        var oldCloud = old
        oldCloud.model = .pcc
        oldCloud.turns = [ChatTurn(prompt: "Histórico", image: nil, answer: "Respuesta anterior", answeredBy: .pcc)]
        let legacyArchive = ChatArchive(directory: directory.appending(path: "legacy"))
        try legacyArchive.save(oldCloud)
        let reopened = try require(ChatState(archive: legacyArchive, inference: test).selected, "No abrió historial anterior")
        precondition(reopened.model == .system && reopened.turns.first?.answeredBy == .pcc)

        state.createProject(named: " Órbita ")
        state.createProject(named: "órbita")
        precondition(state.projects.count == 1 && state.projectError != nil)
        state.dismissProjectError()
        let project = try require(state.projects.first, "Proyecto perdido")
        let fresh = try await state.localContext(for: old, draft: .init())
        let drafting = try await state.localContext(for: old, draft: .init(text: "Borrador"))
        precondition(drafting.fraction > fresh.fraction)

        let bitmap = try require(CGContext(
            data: nil, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ), "No se pudo crear el mapa de bits")
        bitmap.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
        let url = directory.appending(path: "rojo.png")
        let png = try require(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil
        ), "No se pudo crear el PNG")
        CGImageDestinationAddImage(png, try require(bitmap.makeImage(), "Mapa de bits vacío"), nil)
        precondition(CGImageDestinationFinalize(png))
        let clipped = try ChatImage(data: Data(contentsOf: url), name: "Imagen pegada")
        let clippedPixels = try clipped.decoded()
        precondition(clipped.name == "Imagen pegada" && clippedPixels.width == 96)
        do {
            _ = try ChatImage(data: Data("texto".utf8), name: "No es una imagen")
            preconditionFailure("Se aceptó texto como imagen")
        } catch is ChatError {}

        state.attach(.success(url), to: id)
        state.drafts[id]?.text = "¿Qué color tiene?"
        state.send(in: id)
        try await wait { state.generation?.text == "Parcial" }
        state.newChat()
        let second = try require(state.selected, "Sin segundo chat")
        precondition(second.id != id, "La generación debe seguir en el chat original")
        state.drafts[second.id] = .init(text: "Otro chat")
        precondition(!state.canSend(second))
        try await wait { state.generation == nil }
        precondition(state.selected?.id == second.id && state.canSend(second))

        state.selectedID = id
        state.move(id, to: project.id)
        let restoredProject = try archive.loadProjects().first
        precondition(restoredProject?.id == project.id && restoredProject?.name == "Órbita")
        let saved = try require(archive.load().first, "Historial perdido")
        precondition(saved.id == id && saved.projectID == project.id && saved.turns.first?.answer == "Respuesta")
        precondition(saved.turns.first?.contextUsage?.tokens == 128)
        precondition(saved.turns.first?.answeredBy == .system)
        let image = try require(saved.turns.first?.image, "Adjunto perdido")
        let decoded = try image.decoded()
        precondition(decoded.width == 96 && decoded.height == 96)

        test.fail = true
        state.drafts[id] = .init(text: "Segunda pregunta")
        state.send(in: id)
        try await wait { state.generation == nil }
        precondition(state.notices[id] == "Fallo de prueba")
        precondition(test.lastHistory.first?.id == saved.turns.first?.id)

        test.fail = false
        state.retry(in: id)
        try await wait { state.generation?.text == "Parcial" }
        state.stop()
        try await wait { state.generation == nil }
        precondition(state.selected?.turns.last?.answer == nil)
        state.retry(in: id)
        try await wait { state.generation == nil }
        let reloaded = try require(ChatState(archive: archive, inference: test).selected, "No reabrió el chat")
        precondition(reloaded.turns.count == 2 && reloaded.turns.last?.answer == "Respuesta")
        precondition(reloaded.projectID == project.id)
        state.removeEmptyProject(project.id)
        precondition(state.projects.count == 1)
        state.move(id, to: nil)
        state.removeEmptyProject(project.id)
        precondition(state.projects.isEmpty)
        let unfiled = try archive.load().first
        precondition(unfiled?.projectID == nil)
        state.delete(reloaded)
        let remaining = try archive.load()
        precondition(remaining.isEmpty)
        print("Correcto: órdenes de escritorio, HEX, historial antiguo, adjunto, streaming, cambio de chat, cancelación, reintento, contexto y proyectos.")

        if CommandLine.arguments.contains("--mlx-fixture") {
            state.newChat()
            let mlxID = try require(state.selected?.id, "Sin chat para MLX")
            state.selectModel(.qwen, in: mlxID)
            try await wait { state.status.isReady }
            state.drafts[mlxID] = .init(text: "Describe un transistor.")
            let selected = try require(state.selected, "Sin chat para medir contexto MLX")
            let measured = try await state.localContext(for: selected, draft: .init(text: "Describe un transistor."))
            precondition(measured == ContextUsage(tokens: 21, limit: 262144))
            state.send(in: mlxID)
            try await wait { state.generation == nil }
            let saved = try require(archive.load().first(where: { $0.id == mlxID }), "Chat MLX no guardado")
            precondition(saved.model == .qwen && saved.turns.last?.answeredBy == .qwen)
            precondition(saved.turns.last?.answer == "Respuesta verificada.")
            precondition(saved.turns.last?.contextUsage == ContextUsage(tokens: 25, limit: 262144))
            let reopened = ChatState(archive: archive, inference: test)
            precondition(reopened.selected?.model == .qwen)
            print("Correcto: disponibilidad, streaming y persistencia del proveedor MLX con servidor de prueba.")
            let port = ProcessInfo.processInfo.environment["TORII_TEST_MLX_PORT"] ?? "18765"
            precondition(LocalModel.endpoint(from: "https://example.com/v1") == nil)
            precondition(LocalModel.endpoint(from: "http://127.0.0.1@outside.example") == nil)
            let models = try await MLXChatModel.discover(at: "127.0.0.1:\(port)")
            let profile = try require(models.first(where: { $0.name.hasPrefix("/") }), "No apareció el modelo en el catálogo")
            let savedSetting = UserDefaults.standard.data(forKey: "localInferenceModels")
            defer { UserDefaults.standard.set(savedSetting, forKey: "localInferenceModels") }
            try state.addLocalModel(profile)
            try state.addLocalModel(profile)
            precondition(state.localModels.filter { $0 == profile }.count == 1)
            let connected = MLXChatModel(profile: profile)
            await connected.probe()
            precondition(connected.status().isReady)
            let plan = try await connected.plan("Lee el esquema de Moon.", webAllowed: false)
            precondition(plan?.action == .inspect)
            let astable = try await connected.plan("En Moon arma un circuito 555 astable con un LED", webAllowed: false)
            precondition(astable?.action == .create555Astable)
            let limited = try await connected.generate(
                history: [], turn: ChatTurn(prompt: "Respuesta larga.", image: nil)
            ) { _ in }
            precondition(limited.reachedOutputLimit && limited.text == "Respuesta verificada.")
            state.newChat()
            let localID = try require(state.selected?.id, "Sin conversación para el modelo conectado")
            precondition(localID != mlxID && state.selected?.model == .qwen)
            state.selectModel(.local(profile), in: localID)
            state.selectedID = mlxID
            precondition(state.selected?.model == .local(profile))
            let beforeSending = ChatState(archive: archive, inference: test)
            precondition(beforeSending.selected?.id == mlxID && beforeSending.selected?.model == .local(profile))
            state.selectedID = localID
            try await wait { state.status.isReady }
            state.drafts[localID] = .init(text: "Describe un transistor.")
            state.send(in: localID)
            try await wait { state.generation == nil }
            let local = try require(archive.load().first(where: { $0.id == localID }), "Chat conectado no guardado")
            precondition(local.model == .local(profile) && local.turns.last?.answer == "Respuesta verificada.")
            let restarted = ChatState(archive: archive, inference: test)
            precondition(restarted.localModels.contains(profile) && restarted.selected?.model == .local(profile))
            let previousChat = try archive.load().first(where: { $0.id == mlxID })
            precondition(previousChat?.turns.last?.answeredBy == .qwen)
            print("Correcto: descubrimiento, registro persistente, chat y plan de Moon con un proveedor local.")
        }

        precondition(WebResearch.validAutomaticQuery("Documentación actual de Moon EDA"))
        precondition(!WebResearch.validAutomaticQuery("mi contraseña de Moon"))
        precondition(!WebResearch.validAutomaticQuery("circuito en /Users/documentos"))
        if CommandLine.arguments.contains("--moon-tools") {
            let mlx = MLXChatModel()
            await mlx.probe()
            let fact = try await mlx.plan("Recuerda que el voltaje nominal de este proyecto es 5 V.", webAllowed: false)
            guard fact?.action == .rememberNote else { throw ChatError("No seleccionó la memoria local.") }
            let projectID = UUID()
            var note = ChatTurn(prompt: "Recuerda el voltaje", image: nil)
            note.memoryNote = "Voltaje nominal 5 V"
            var saved = Conversation(projectID: projectID)
            saved.turns = [note]
            let reopened = try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(saved))
            let nextChat = Conversation(projectID: projectID)
            precondition(nextChat.recall(from: [reopened], about: "voltaje").first?.contains("5 V") == true)
            precondition(Conversation().recall(from: [reopened], about: "voltaje").isEmpty)
            let prompt = "Cambia R1 a 470 ohmios en Moon y después simula en DC."
            let route = try await mlx.plan(prompt, webAllowed: false)
            guard route?.action == .workMoon else { throw ChatError("Ruta: \(String(describing: route?.action))") }
            let sheet = #"{"components":[{"name":"R1","type":"R","value":"330","pinCount":2}],"wireCount":8,"revision":"fixture"}"#
            let planned = try await mlx.plan(prompt, webAllowed: false, moonResults: [sheet])
            guard planned?.action == .edit, planned?.edits?.count == 1,
                  let edit = planned?.edits?.first, edit.kind == "set_value", edit.target == "R1", edit.value == 470 else {
                throw ChatError("Plan de edición incorrecto: \(String(describing: planned))")
            }
            let verified = sheet.replacingOccurrences(of: "330", with: "470")
            let applied = #"{"message":"Moon aplicó la edición. Puedes deshacerla.","applied":["Cambiar R1 (R) a 470 Ω"]}"#
            let next = try await mlx.plan(prompt, webAllowed: false, moonResults: [applied, verified], moonActions: [.answer, .simulateDC])
            guard next?.action == .simulateDC else { throw ChatError("Siguiente paso: \(String(describing: next?.action))") }
            print("Correcto: Qwen pidió editar R1, leyó el resultado y pidió simular.")
        }

        if CommandLine.arguments.contains("--moon-e2e") || CommandLine.arguments.contains("--oscillator-e2e") {
            let oscillator = CommandLine.arguments.contains("--oscillator-e2e")
            state.newChat()
            let chatID = try require(state.selected?.id, "Sin chat para Moon")
            state.selectModel(.qwen, in: chatID)
            try await wait { state.status.isReady }
            state.drafts[chatID] = .init(text: oscillator ? "En Moon arma un oscilador RC analógico con un 741 y un LED." :
                                            "Cambia R1 a 470 ohmios en Moon y después simula en DC.")
            state.send(in: chatID)
            for _ in 0..<600 where state.generation != nil { try await Task.sleep(for: .milliseconds(200)) }
            let reply = try archive.load().first(where: { $0.id == chatID })?.turns.last?.moonReceipt ?? ""
            let expected = oscillator ? ["LM741", "1.34 Hz", "3.88 mA"] : ["470", "Simulación DC", "mA"]
            guard expected.allSatisfy(reply.contains) else {
                throw ChatError("Moon no completó la edición y simulación: \(reply) \(state.notices[chatID] ?? "")")
            }
            print(reply)
        }

        if CommandLine.arguments.contains("--mlx-vision") {
            let mlx = MLXChatModel()
            await mlx.probe { print($0.text) }
            precondition(mlx.status().acceptsImages)
            let current = try require(try await mlx.plan("Busca fuentes públicas sobre la versión más reciente de macOS.", webAllowed: true),
                                      "No hubo decisión para una pregunta actual")
            precondition(current.action == .web && WebResearch.validAutomaticQuery(current.query))
            let stable = try require(try await mlx.plan("¿Qué es un transistor?", webAllowed: true), "No hubo decisión para una definición")
            precondition(stable.action == .answer)
            let opensMoon = try await mlx.plan("intenata abrir moon", webAllowed: true)
            precondition(opensMoon?.action == .openApp && opensMoon?.query.lowercased() == "moon")
            let ledPrompt = "modifica ese circuito, elimina los componentes no necesarios. Quiero un circuito que encienda un led"
            let moonHistory = [ChatTurn(prompt: "Estoy trabajando en Moon EDA.", image: nil, answer: "Entendido."),
                               ChatTurn(prompt: "El esquema tiene una fuente y dos resistencias.", image: nil, answer: "Entendido.")]
            let variants: [(String, [ChatTurn], MLXChatModel.Plan.Action)] = [
                ("Hola Torii, abre moon y dime que ves en el canvas", [], .inspect),
                ("¿Cómo puedo abrir Moon?", [], .answer),
                (ledPrompt, [], .replaceWithLED),
                ("Dale, procedé con ese cambio.", [ChatTurn(prompt: ledPrompt, image: nil)], .replaceWithLED),
                ("Quiero saber qué componentes hay en la hoja activa de Moon; pon la aplicación en marcha si todavía está cerrada.", [], .inspect),
                ("Échale un ojo al esquema de esa app y dime qué piezas hay.", moonHistory, .inspect),
                ("Pon en primer plano el editor que mencioné.", moonHistory, .openApp),
                ("No abras esa app. ¿Qué significa GND?", moonHistory, .answer),
                ("¿Cómo podría quitar todos los elementos de la hoja?", moonHistory, .answer),
                ("Borra todo salvo la fuente.", moonHistory, .answer)
            ]
            var failures: [String] = []
            for (prompt, context, expected) in variants {
                let plan = try await mlx.plan(prompt, history: context, webAllowed: true)
                if plan?.action != expected {
                    failures.append("\(prompt) → \(plan?.action.rawValue ?? "sin acción"); esperaba \(expected.rawValue)")
                }
            }
            if !failures.isEmpty { throw ChatError(failures.joined(separator: "\n")) }
            let new = try await mlx.plan("Crea un circuito que encienda un LED.", webAllowed: true)
            precondition(new?.action == .createLED)
            let imageFile = URL(filePath: try require(CommandLine.arguments.last, "Falta ruta de la imagen"))
            let image = try ChatImage(url: imageFile)
            let visual = try await mlx.generate(history: [], turn: ChatTurn(prompt: "Di solo la forma y el color de la figura central.", image: image)) { _ in }
            precondition(visual.text.localizedCaseInsensitiveContains("verde"))
            precondition(visual.text.folding(options: .diacriticInsensitive, locale: nil).localizedCaseInsensitiveContains("triang"))
            print("Correcto: visión real y decisión semántica sobre cuándo buscar en internet.")
        }

        if CommandLine.arguments.contains("--moon-live") {
            let mlx = MLXChatModel()
            await mlx.probe()
            let plan = try require(try await mlx.plan("Inspecciona la netlist de mi circuito abierto en Moon.", webAllowed: true),
                                   "Qwen no propuso una acción de Moon")
            precondition(plan.action == .inspect)
            let result = try await MoonBridge.perform(plan.action)
            let snapshot = try require(try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any], "Moon devolvió un formato incorrecto")
            precondition(!(snapshot["components"] as? [Any] ?? []).isEmpty)
            precondition(!(snapshot["connections"] as? [String: String] ?? [:]).isEmpty)
            let draft = ChatTurn(prompt: "¿Qué componentes hay en Moon?", image: nil, moonContext: result)
            let answer = try await mlx.generate(history: [], turn: draft) { _ in }
            precondition(!answer.text.isEmpty)
            print("Correcto: Qwen seleccionó inspección, Torii recibió la netlist de Moon y Qwen contestó con ese estado.")
        }

        if CommandLine.arguments.contains("--research") {
            let sources = try await WebResearch.search("motor de corriente continua")
            precondition(!sources.isEmpty && sources.allSatisfy { !$0.excerpt.isEmpty && $0.url.scheme == "https" })
            print("Correcto: consulta real y extractos web con enlaces. \(sources.map(\.title))")
        }

        if CommandLine.arguments.contains("--spotify") {
            let requests: [(String, String?, DesktopIntent?)] = [
                ("ahora busca en spotify mi top de canciones", nil, .spotify(.personalTop)),
                ("busca en spotify una playlist de mi top de canciones 2026", nil, .spotify(.wrapped(2026))),
                ("abre spotify, vamos a ver mi wrapped", nil, .spotify(.wrapped(nil))),
                ("Me apetece escuchar a Björk, lo hacemos en Spotify", nil, .spotify(.search("Björk", playbackRequested: true))),
                ("¿Puedes localizar a Daft Punk dentro de Spotify?", nil, .spotify(.search("Daft Punk", playbackRequested: false))),
                ("Ahora sí, pon algo suyo", "Busca a Rosalía en Spotify", .spotify(.search("Rosalía", playbackRequested: true))),
                ("No pongas música en Spotify", nil, nil),
                ("¿Qué es Spotify?", nil, nil),
                ("Sí, pero no abras la app", "Abre Spotify", nil)
            ]
            for (text, previous, expected) in requests {
                let interpreted = await DesktopInterpreter.interpretSpotify(text, previous: previous)
                guard interpreted == expected else { throw ChatError("\(text): \(String(describing: interpreted))") }
                print("Correcto: \(text)")
            }
        }

        if CommandLine.arguments.contains("--native") {
            let models = AppleChatModels()
            let local = models.status()
            print("Modelo local: \(local.text), imágenes: \(local.acceptsImages)")
            guard local.isReady else { throw ChatError(local.text) }
            let firstTurn = ChatTurn(prompt: "Recuerda que la palabra clave es faro. Responde «entendido».", image: nil)
            var snapshots = 0
            let answer = try await models.generate(history: [], turn: firstTurn) { _ in snapshots += 1 }
            precondition(snapshots > 0)
            var oldRefusal = ChatTurn(prompt: "¿Qué es un arranque en derivación?", image: nil)
            oldRefusal.answer = "No puedo proporcionar definiciones técnicas. Solo Torii puede confirmar que un archivo existe o que se guardó."
            var oldIdentity = ChatTurn(prompt: "¿Tú eres Torii?", image: nil)
            oldIdentity.answer = "No soy Torii. Soy un modelo de lenguaje desarrollado por Apple."
            let identity = try await models.generate(history: [oldIdentity], turn: ChatTurn(prompt: "¿Cómo te llamas?", image: nil)) { _ in }
            precondition(identity.text.localizedCaseInsensitiveContains("Torii") && !identity.text.localizedCaseInsensitiveContains("no soy Torii"), identity.text)
            let electronics = try await models.generate(history: [oldRefusal], turn: ChatTurn(prompt: "¿Qué es un transistor?", image: nil)) { _ in }
            precondition(electronics.text.localizedCaseInsensitiveContains("semiconductor") ||
                         (electronics.text.localizedCaseInsensitiveContains("interruptor") &&
                          electronics.text.localizedCaseInsensitiveContains("amplifi")), electronics.text)
            print("Correcto: identidad de Torii y respuesta técnica con historial anterior.")
            let baseline = try await models.localContext(history: [], draft: nil)
            let withDraft = try await models.localContext(history: [], draft: firstTurn)
            precondition(baseline.limit > 0 && withDraft.tokens > baseline.tokens)
            print("Correcto: medición local de \(withDraft.tokens)/\(withDraft.limit) tokens con borrador.")
            var prior = firstTurn
            prior.answer = answer.text
            let followUp = ChatTurn(prompt: "¿Qué palabra clave te pedí recordar? Responde solo con esa palabra.", image: nil)
            let recalled = try await models.generate(history: [prior], turn: followUp) { _ in }
            precondition(recalled.text.localizedCaseInsensitiveContains("faro"), "Respuesta inesperada: \(recalled)")
            print("Correcto: generación local nativa por streaming y contexto entre turnos.")

            guard local.acceptsImages else { throw ChatError("El entorno no ofrece visión local.") }
            let visual = ChatTurn(prompt: "¿Qué color tiene la imagen? Responde en español.", image: image)
            let color = try await models.generate(history: [], turn: visual) { _ in }
            precondition(color.text.localizedCaseInsensitiveContains("roj"), "Respuesta visual inesperada: \(color)")
            let imageContext = try await models.localContext(history: [], draft: visual)
            precondition(imageContext.tokens > baseline.tokens)
            print("Correcto: medición de contexto con imagen.")
            var previousVisual = visual
            previousVisual.answer = color.text
            let visualFollowUp = ChatTurn(prompt: "¿Qué color viste en la imagen anterior?", image: nil)
            let recalledColor = try await models.generate(
                history: [previousVisual], turn: visualFollowUp
            ) { _ in }
            precondition(recalledColor.text.localizedCaseInsensitiveContains("roj"))
            print("Correcto: imagen procesada localmente y reutilizada en el historial.")
        }
    }

    @MainActor
    static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<250 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(4))
        }
        throw ChatError("Tiempo agotado en la prueba")
    }

    static func require<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw ChatError(message) }
        return value
    }
}
