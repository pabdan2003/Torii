import CoreGraphics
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
        let directory = URL.temporaryDirectory.appending(path: "BrumaSmoke-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = ChatArchive(directory: directory)
        let test = TestInference()
        let state = ChatState(archive: archive, inference: test)
        let id = try require(state.selected?.id, "Sin chat inicial")

        precondition(DesktopIntent(text: "¿Puedes tomar una captura de pantalla de mi escritorio?") == .capture(screen: true))
        precondition(DesktopIntent(text: "Toma una captura de Safari") == .capture(screen: false))
        precondition(DesktopIntent(text: "Abre Calculadora") == .openApp("Calculadora"))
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

        if CommandLine.arguments.contains("--native") {
            let models = AppleChatModels()
            let local = models.status()
            print("Modelo local: \(local.text), imágenes: \(local.acceptsImages)")
            guard local.isReady else { throw ChatError(local.text) }
            let firstTurn = ChatTurn(prompt: "Recuerda que la palabra clave es faro. Responde «entendido».", image: nil)
            var snapshots = 0
            let answer = try await models.generate(history: [], turn: firstTurn) { _ in snapshots += 1 }
            precondition(snapshots > 0)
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
