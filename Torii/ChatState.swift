import Foundation
import Observation

@MainActor
@Observable
final class ChatState {
    struct Draft: Equatable {
        var text = ""
        var image: ChatImage?
        var document: ChatDocument?
        var researchesWeb = false
        var searchTerms = ""
    }

    struct Generation {
        let conversationID: UUID
        let turnID: UUID
        let model: ChatModel
        var text = ""
        var stopping = false
    }

    private(set) var projects: [ChatProject] = []
    private(set) var projectError: String?
    private(set) var conversations: [Conversation] = []
    var selectedID: UUID?
    var automaticWeb = UserDefaults.standard.object(forKey: "qwenAutomaticWeb") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automaticWeb, forKey: "qwenAutomaticWeb") }
    }
    var drafts: [UUID: Draft] = [:]
    private(set) var generation: Generation?
    private(set) var desktopActionID: UUID?
    private(set) var notices: [UUID: String] = [:]
    private(set) var archiveError: String?
    private(set) var status = ModelStatus(text: "Comprobando disponibilidad…")
    private(set) var selectedModel: ChatModel = .system

    private let archive: ChatArchive
    private let inference: any ChatInference
    private let qwen = MLXChatModel()
    private(set) var localModels: [LocalModel] = {
        guard let data = UserDefaults.standard.data(forKey: "localInferenceModels") else { return [] }
        return (try? JSONDecoder().decode([LocalModel].self, from: data)) ?? []
    }()
    private var localProviders: [LocalModel: MLXChatModel] = [:]
    private var task: Task<Void, Never>?
    private var startupTasks: [ChatModel: Task<Void, Never>] = [:]

    init(archive: ChatArchive = .local, inference: any ChatInference = AppleChatModels()) {
        self.archive = archive
        self.inference = inference
        let savedModel = UserDefaults.standard.data(forKey: "selectedInferenceModel")
            .flatMap { try? JSONDecoder().decode(ChatModel.self, from: $0) }
        do {
            projects = try archive.loadProjects()
            conversations = try archive.load().map { stored in
                var local = stored
                if local.model == .pcc { local.model = .system }
                return local
            }
            let preferred = savedModel ?? conversations.first?.model ?? .system
            if case .local(let model) = preferred, !localModels.contains(model) {
                selectedModel = .system
            } else {
                selectedModel = preferred == .pcc ? .system : preferred
            }
            selectedID = conversations.first?.id
            if selectedID == nil { newChat() }
        } catch {
            archiveError = "No se pudo abrir el historial. Los archivos siguen en su carpeta de datos. \(error.localizedDescription)"
        }
        refreshStatus()
    }

    var selected: Conversation? { selectedID.flatMap { conversationForInference($0) } }

    private func conversationForInference(_ id: UUID) -> Conversation? {
        guard var conversation = conversations.first(where: { $0.id == id }) else { return nil }
        conversation.model = selectedModel
        return conversation
    }

    private func provider(for model: ChatModel) -> any ChatInference {
        switch model {
        case .qwen: return qwen
        case .local(let profile):
            if let existing = localProviders[profile] { return existing }
            let provider = MLXChatModel(profile: profile)
            localProviders[profile] = provider
            return provider
        default: return inference
        }
    }

    func addLocalModel(_ model: LocalModel) throws {
        guard !localModels.contains(model) else { return }
        let updated = localModels + [model]
        UserDefaults.standard.set(try JSONEncoder().encode(updated), forKey: "localInferenceModels")
        localModels = updated
    }

    func removeLocalModel(_ model: LocalModel, from root: URL = LocalModel.mlxRoot) throws {
        guard generation == nil, localModels.contains(model) else { return }
        let selection = ChatModel.local(model)
        let updated = localModels.filter { $0 != model }
        let data = try JSONEncoder().encode(updated)
        let fallback = try JSONEncoder().encode(ChatModel.system)
        startupTasks.removeValue(forKey: selection)?.cancel()
        localProviders.removeValue(forKey: model)?.stopManagedRuntime()
        if let id = model.importID {
            do {
                try FileManager.default.removeItem(at: LocalModel.importDirectory(id, in: root))
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                // The copied weights may already have been removed outside Torii.
            } catch {
                if selectedModel == selection { refreshStatus() }
                throw error
            }
        }
        UserDefaults.standard.set(data, forKey: "localInferenceModels")
        localModels = updated
        if selectedModel == selection {
            UserDefaults.standard.set(fallback, forKey: "selectedInferenceModel")
            selectedModel = .system
            refreshStatus()
        }
    }

    func refreshStatus() {
        let model = selectedModel
        let generatingModel = generation?.model
        if model.usesBundledMLX, let generatingModel, generatingModel != model, generatingModel.usesBundledMLX {
            status = ModelStatus(text: "El otro modelo MLX está terminando una respuesta.", isPreparing: true)
            return
        }
        for (previous, backend) in [(ChatModel.qwen, qwen)] + localProviders.map({ (.local($0.key), $0.value) })
        where previous.usesBundledMLX && previous != model && previous != generatingModel {
            startupTasks.removeValue(forKey: previous)?.cancel()
            backend.stopManagedRuntime()
        }
        status = status(for: model)
        guard startupTasks[model] == nil, let backend = provider(for: model) as? MLXChatModel else { return }
        startupTasks[model] = Task {
            await backend.probe { update in
                if !Task.isCancelled, selectedModel == model { status = update }
            }
            if !Task.isCancelled { startupTasks[model] = nil }
        }
    }

    func status(for model: ChatModel) -> ModelStatus {
        provider(for: model).status()
    }

    func selectModel(_ model: ChatModel, in id: UUID) {
        if case .local(let profile) = model, !localModels.contains(profile) { return }
        guard model != .pcc, generation == nil, desktopActionID != id, selectedID == id,
              let data = try? JSONEncoder().encode(model) else { return }
        UserDefaults.standard.set(data, forKey: "selectedInferenceModel")
        selectedModel = model
        refreshStatus()
    }

    func newChat(in projectID: UUID? = nil) {
        guard archiveError == nil else { return }
        if let empty = conversations.first(where: { $0.projectID == projectID && $0.turns.isEmpty && (drafts[$0.id] ?? Draft()) == Draft() }) {
            selectedID = empty.id
            return
        }
        var conversation = Conversation()
        conversation.projectID = projectID
        conversations.insert(conversation, at: 0)
        selectedID = conversation.id
    }

    func createProject(named name: String) {
        guard archiveError == nil else { return }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        guard !projects.contains(where: { $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame }) else {
            projectError = "Ya existe un proyecto con ese nombre."
            return
        }
        let updated = (projects + [ChatProject(name: title)]).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        saveProjects(updated)
    }

    func removeEmptyProject(_ id: UUID) {
        guard !conversations.contains(where: { $0.projectID == id }) else { return }
        saveProjects(projects.filter { $0.id != id })
    }

    private func saveProjects(_ updated: [ChatProject]) {
        do {
            try archive.saveProjects(updated)
            projects = updated
        } catch {
            projectError = "No se pudieron guardar los proyectos. \(error.localizedDescription)"
        }
    }

    func dismissProjectError() { projectError = nil }

    func move(_ id: UUID, to projectID: UUID?) {
        guard generation?.conversationID != id, desktopActionID != id,
              var conversation = conversations.first(where: { $0.id == id }),
              conversation.projectID != projectID else { return }
        conversation.projectID = projectID
        _ = commit(conversation, persist: !conversation.turns.isEmpty)
    }

    func localContext(for conversation: Conversation, draft: Draft) async throws -> ContextUsage {
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let turn = text.isEmpty && draft.image == nil && draft.document == nil ? nil
            : ChatTurn(prompt: text, image: draft.image, document: draft.document)
        return try await provider(for: conversation.model).localContext(history: conversation.turns, draft: turn)
    }

    func delete(_ conversation: Conversation) {
        guard generation?.conversationID != conversation.id, desktopActionID != conversation.id else { return }
        do {
            try archive.delete(conversation.id)
            conversations.removeAll { $0.id == conversation.id }
            drafts.removeValue(forKey: conversation.id)
            notices.removeValue(forKey: conversation.id)
            if selectedID == conversation.id { selectedID = conversations.first?.id }
            if conversations.isEmpty { newChat() }
        } catch {
            notices[conversation.id] = "No se pudo eliminar el chat. \(error.localizedDescription)"
        }
    }

    @discardableResult
    func attach(_ result: Result<URL, any Error>, to id: UUID) -> Bool {
        guard conversations.contains(where: { $0.id == id }) else { return false }
        do {
            let image = try ChatImage(url: result.get())
            attach(image, to: id)
            return true
        } catch {
            notices[id] = error.localizedDescription
            return false
        }
    }

    func attachCapture(_ result: Result<ChatImage, any Error>, to id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        switch result {
        case .success(let image):
            attach(image, to: id)
        case .failure(let error):
            notices[id] = "No se pudo capturar la ventana. \(error.localizedDescription)"
        }
    }

    func attach(_ image: ChatImage, to id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        drafts[id, default: Draft()].image = image
        notices.removeValue(forKey: id)
    }

    func attachDocument(_ result: Result<URL, any Error>, to id: UUID) async {
        do {
            let url = try result.get()
            let document = try await Task.detached { try ChatDocument.read(url) }.value
            guard conversations.contains(where: { $0.id == id }) else { return }
            drafts[id, default: Draft()].document = document
            notices.removeValue(forKey: id)
        } catch {
            showNotice(error.localizedDescription, in: id)
        }
    }

    func showNotice(_ text: String, in id: UUID) {
        if conversations.contains(where: { $0.id == id }) { notices[id] = text }
    }

    func clearNotice(in id: UUID) { notices.removeValue(forKey: id) }

    func completeDesktopRequest(in id: UUID, original: String, replacement: String = "") {
        if drafts[id]?.text == original { drafts[id]?.text = replacement }
    }

    func beginSourceWork(in id: UUID, prompt: String, image: ChatImage?) -> UUID? {
        guard var conversation = conversations.first(where: { $0.id == id }) else { return nil }
        let turn = ChatTurn(prompt: prompt, image: image, isDesktopAction: true)
        conversation.turns.append(turn)
        conversation.updated = .now
        guard commit(conversation) else { return nil }
        drafts.removeValue(forKey: id)
        return turn.id
    }

    func finishSourceWork(in id: UUID, turnID: UUID, file: URL?, bookmark: Data?, message: String? = nil) {
        guard var conversation = conversations.first(where: { $0.id == id }),
              let index = conversation.turns.firstIndex(where: { $0.id == turnID }) else { return }
        conversation.turns[index].savedFileURL = file
        conversation.turns[index].savedFileBookmark = bookmark
        if let message {
            conversation.turns[index].answer = message
        } else if let file {
            conversation.turns[index].answer = "Guardé «\(file.lastPathComponent)» en \(file.deletingLastPathComponent().path(percentEncoded: false))."
        } else {
            conversation.turns[index].answer = "Tarea cancelada."
        }
        _ = commit(conversation, keepOnFailure: true)
    }

    func rememberSourceAccess(in id: UUID, turnID: UUID, bookmark: Data) {
        guard var conversation = conversations.first(where: { $0.id == id }),
              let index = conversation.turns.firstIndex(where: { $0.id == turnID }) else { return }
        conversation.turns[index].savedFileBookmark = bookmark
        _ = commit(conversation)
    }

    func performDesktopAction(
        in id: UUID, original: String, savedFileURL: URL? = nil,
        operation: @escaping @MainActor () async -> String
    ) async {
        await performDesktopAction(in: id, original: original, savedFileURL: savedFileURL, reporting: {
            (await operation(), nil)
        })
    }

    func performDesktopAction(
        in id: UUID, original: String, savedFileURL: URL? = nil,
        reporting operation: @escaping @MainActor () async -> (String, ChatImage?)
    ) async {
        guard desktopActionID == nil, generation?.conversationID != id,
              var conversation = conversations.first(where: { $0.id == id }) else { return }
        let draftMatches = drafts[id]?.text == original
        let turn = ChatTurn(prompt: original, image: draftMatches ? drafts[id]?.image : nil, isDesktopAction: true)
        conversation.turns.append(turn)
        conversation.updated = .now
        guard commit(conversation) else { return }
        desktopActionID = id
        defer { desktopActionID = nil }
        if draftMatches { drafts.removeValue(forKey: id) }
        let (outcome, resultImage) = await operation()
        guard var saved = conversations.first(where: { $0.id == id }),
              let index = saved.turns.firstIndex(where: { $0.id == turn.id }) else { return }
        saved.turns[index].answer = outcome
        saved.turns[index].resultImage = resultImage
        saved.turns[index].savedFileURL = savedFileURL
        _ = commit(saved, keepOnFailure: true)
    }

    func canSend(_ conversation: Conversation) -> Bool {
        let draft = drafts[conversation.id] ?? Draft()
        let status = status(for: selectedModel)
        guard generation == nil, desktopActionID != conversation.id, status.isReady else { return false }
        if !status.acceptsImages && draft.image != nil { return false }
        return !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            (!draft.researchesWeb && (draft.image != nil || draft.document != nil))
    }

    func send(in id: UUID, localAnswer: String? = nil) {
        guard var conversation = conversationForInference(id),
              canSend(conversation), let draft = drafts[id] else { return }
        let prompt = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchTerms = draft.searchTerms.trimmingCharacters(in: .whitespacesAndNewlines)
        let turn = ChatTurn(prompt: prompt, image: draft.image,
                            answer: localAnswer, isDesktopAction: localAnswer == nil ? nil : true,
                            document: draft.document, researchQuery: draft.researchesWeb ? (searchTerms.isEmpty ? prompt : searchTerms) : nil)
        conversation.turns.append(turn)
        conversation.updated = .now
        guard commit(conversation) else { return }
        drafts.removeValue(forKey: id)
        if localAnswer == nil {
            generate(turn, in: conversation)
        } else {
            notices.removeValue(forKey: id)
        }
    }

    func retry(in id: UUID) {
        guard generation == nil, desktopActionID != id, let conversation = conversationForInference(id),
              status(for: conversation.model).isReady,
              let turn = conversation.turns.last, turn.answer == nil, turn.isDesktopAction != true else { return }
        generate(turn, in: conversation)
    }

    func stop() {
        generation?.stopping = true
        task?.cancel()
    }

    private func generate(_ turn: ChatTurn, in conversation: Conversation) {
        let id = conversation.id
        notices.removeValue(forKey: id)
        generation = Generation(conversationID: id, turnID: turn.id, model: conversation.model)
        task = Task {
            defer {
                generation = nil
                task = nil
                refreshStatus()
            }

            do {
                var turn = turn
                var note: String?
                if let backend = provider(for: conversation.model) as? MLXChatModel,
                   turn.researchQuery == nil, turn.document == nil, turn.image == nil {
                    let history = Array(conversation.turns.dropLast().suffix(3))
                    let canUseWeb = automaticWeb && WebResearch.validAutomaticQuery(turn.prompt, maxLength: 800)
                    if let plan = try? await backend.plan(turn.prompt, history: history, webAllowed: canUseWeb) {
                        try Task.checkCancellation()
                        switch plan.action {
                        case .web where canUseWeb:
                            // Build the outgoing query from this turn alone, without the conversation history.
                            let search = history.isEmpty ? plan : try? await backend.plan(turn.prompt, webAllowed: true)
                            if let search, search.action == .web, WebResearch.validAutomaticQuery(search.query) {
                                turn.researchQuery = search.query
                            }
                        case .workMoon:
                            await workInMoon(turn, conversation: conversation, history: history, backend: backend)
                            return
                        case .rememberNote:
                            let note = plan.query.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !note.isEmpty, note.count <= 600 else {
                                throw ChatError("Indica qué quieres guardar en una nota breve.")
                            }
                            var updated = conversation
                            updated.turns[updated.turns.count - 1].memoryNote = note
                            updated.turns[updated.turns.count - 1].isDesktopAction = true
                            let scope = conversation.projectID == nil ? "este chat" : "este proyecto"
                            updated.turns[updated.turns.count - 1].answer = "Guardé en la memoria de \(scope): «\(note)»."
                            _ = commit(updated, keepOnFailure: true)
                            return
                        case .inspect, .deleteSelection, .clearCanvas, .createLED, .replaceWithLED, .openApp, .createRCOscillator, .create555Astable:
                            notices[id] = switch plan.action {
                            case .openApp: "Abriendo la aplicación…"
                            case .inspect: "Leyendo el esquema de Moon…"
                            case .createLED: "Creando el circuito en Moon…"
                            case .createRCOscillator, .create555Astable: "Construyendo y simulando el oscilador en Moon…"
                            default: "Confirma la acción en Moon."
                            }
                            let result: String
                            if plan.action == .openApp {
                                let name = plan.query.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty, name.count <= 80,
                                      !name.contains(where: \.isNewline),
                                      name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:;<>|")) == nil else {
                                    throw ChatError("Indícame el nombre de la aplicación que quieres abrir.")
                                }
                                let app: DesktopApp
                                if let known = DesktopApp.resolve(name) {
                                    app = known
                                } else {
                                    let urls = await Task.detached { DesktopApp.indexedAppURLs(named: name) }.value
                                    try Task.checkCancellation()
                                    let apps = Set(urls).compactMap { try? DesktopApp.selected(at: $0) }
                                    guard apps.count == 1, let match = apps.first else {
                                        throw ChatError("No encontré una sola aplicación llamada «\(name)». Indícame su nombre exacto.")
                                    }
                                    app = match
                                }
                                try await app.open()
                                result = "Abrí «\(app.name)»."
                            } else {
                                result = try await MoonBridge.perform(plan.action)
                            }
                            try Task.checkCancellation()
                            notices.removeValue(forKey: id)
                            if plan.action == .inspect {
                                turn.moonContext = String(result.prefix(6000))
                            } else {
                                var updated = conversation
                                updated.turns[updated.turns.count - 1].isDesktopAction = true
                                updated.turns[updated.turns.count - 1].answer = result
                                if plan.action != .openApp { updated.turns[updated.turns.count - 1].moonReceipt = result }
                                updated.updated = .now
                                _ = commit(updated, keepOnFailure: true)
                                return
                            }
                        default: break
                        }
                    }
                    try Task.checkCancellation()
                }
                if let query = turn.researchQuery, turn.webSources == nil {
                    notices[id] = "Buscando «\(query)» en internet…"
                    do {
                        turn.webSources = try await WebResearch.search(query)
                    } catch {
                        try Task.checkCancellation()
                        if conversation.turns.last?.researchQuery != nil { throw error }
                        note = "La búsqueda automática no devolvió fuentes."
                    }
                    try Task.checkCancellation()
                    notices.removeValue(forKey: id)
                }
                if conversation.model.usesAgentTools, turn.researchQuery == nil {
                    turn.localRecall = conversation.recall(from: conversations, about: turn.prompt)
                }
                let reply = try await provider(for: conversation.model).generate(
                    history: Array(conversation.turns.dropLast()), turn: turn
                ) { snapshot in
                    generation?.text = snapshot
                }
                try Task.checkCancellation()
                var updated = conversation
                updated.turns[updated.turns.count - 1].webSources = turn.webSources
                updated.turns[updated.turns.count - 1].researchQuery = turn.researchQuery
                updated.turns[updated.turns.count - 1].moonContext = turn.moonContext
                updated.turns[updated.turns.count - 1].answer = note.map { "\($0)\n\n\(reply.text)" } ?? reply.text
                updated.turns[updated.turns.count - 1].contextUsage = reply.context
                updated.turns[updated.turns.count - 1].reachedOutputLimit = reply.reachedOutputLimit ? true : nil
                updated.turns[updated.turns.count - 1].answeredBy = conversation.model
                updated.updated = .now
                _ = commit(updated, keepOnFailure: true)
            } catch {
                notices[id] = Task.isCancelled
                    ? "Respuesta detenida. Puedes reintentar el mensaje."
                    : error.localizedDescription
            }
        }
    }

    private func workInMoon(_ turn: ChatTurn, conversation: Conversation, history: [ChatTurn],
                            backend: MLXChatModel) async {
        let id = conversation.id
        var updated = conversation
        let memory = conversation.recall(from: conversations, about: turn.prompt).map { "Memoria histórica, puede estar desactualizada: \($0)" }
        var summaries: [String] = []
        defer { if !summaries.isEmpty { notices.removeValue(forKey: id) } }
        var editsMade = false
        func saveProgress() {
            updated.turns[updated.turns.count - 1].isDesktopAction = true
            updated.turns[updated.turns.count - 1].moonReceipt = summaries.joined(separator: "\n")
            updated.turns[updated.turns.count - 1].answer = summaries.joined(separator: "\n\n")
            updated.updated = .now
            _ = commit(updated, keepOnFailure: true)
        }
        do {
            notices[id] = "Leyendo el esquema de Moon…"
            var snapshot = try await MoonBridge.perform(.inspect)
            var results: [String] = []
            for _ in 0..<2 {
                try Task.checkCancellation()
                let available: [MLXChatModel.Plan.Action] = editsMade ? [.answer, .simulateDC] : [.answer, .edit, .simulateDC, .createLED]
                guard let next = try await backend.plan(turn.prompt, history: history, webAllowed: false,
                                                    moonResults: memory + results + [String(snapshot.prefix(9000))],
                                                    moonActions: available) else {
                    throw ChatError("El modelo no pudo preparar el siguiente paso de Moon.")
                }
                try Task.checkCancellation()
                switch next.action {
                case .edit where !editsMade:
                    guard let edits = next.edits, !edits.isEmpty,
                          let revision = MoonBridge.report(snapshot)["revision"] as? String else {
                        throw ChatError("Moon no recibió una edición válida para la hoja activa.")
                    }
                    notices[id] = "Confirma la edición en Moon."
                    let result = try await MoonBridge.perform(.edit, edits: edits, revision: revision)
                    let report = MoonBridge.report(result)
                    if report["cancelled"] as? Bool == true {
                        summaries.append("Edición cancelada en Moon.")
                        saveProgress()
                        return
                    }
                    guard let applied = report["applied"] as? [String], !applied.isEmpty else {
                        throw ChatError("Moon no confirmó la edición.")
                    }
                    summaries.append("Moon aplicó: \(applied.joined(separator: "; ")).")
                    editsMade = true
                    results.append(result)
                    saveProgress()
                    snapshot = try await MoonBridge.perform(.inspect)
                case .createLED where !editsMade:
                    let result = try await MoonBridge.perform(.createLED)
                    summaries.append(result)
                    editsMade = true
                    results.append(result)
                    saveProgress()
                    snapshot = try await MoonBridge.perform(.inspect)
                case .simulateDC:
                    notices[id] = "Simulando la hoja activa…"
                    guard let revision = MoonBridge.report(snapshot)["revision"] as? String else {
                        throw ChatError("Vuelve a leer la hoja antes de simularla.")
                    }
                    let report = MoonBridge.report(try await MoonBridge.perform(.simulateDC, revision: revision))
                    let volts = report["voltages"] as? [String: Double] ?? [:]
                    let currents = report["resistorCurrents"] as? [String: Double] ?? [:]
                    let nodes = volts.sorted { $0.key < $1.key }.prefix(12).map { "\($0.key) = \(String(format: "%.4g", $0.value)) V" }
                    let resistors = currents.sorted { $0.key < $1.key }.prefix(12).map { "\($0.key) = \(String(format: "%.4g", $0.value * 1000)) mA" }
                    guard !nodes.isEmpty else { throw ChatError("Moon no devolvió mediciones DC.") }
                    summaries.append((["Simulación DC de Moon"] + nodes + resistors).joined(separator: "\n"))
                    saveProgress()
                    return
                default:
                    if summaries.isEmpty { throw ChatError("No pude identificar una acción compatible. Indica qué componente, terminal o medida necesitas.") }
                    return
                }
            }
        } catch {
            let message = Task.isCancelled ? "Acción detenida." : error.localizedDescription
            if summaries.isEmpty {
                notices[id] = message
            } else {
                summaries.append(message)
                saveProgress()
            }
        }
    }

    @discardableResult
    private func commit(_ conversation: Conversation, persist: Bool = true, keepOnFailure: Bool = false) -> Bool {
        guard let index = conversations.firstIndex(where: { $0.id == conversation.id }) else { return false }
        do {
            if persist { try archive.save(conversation) }
            conversations[index] = conversation
            conversations.sort { $0.updated > $1.updated }
            notices.removeValue(forKey: conversation.id)
            return true
        } catch {
            if keepOnFailure { conversations[index] = conversation }
            notices[conversation.id] = "No se pudo guardar el historial. \(error.localizedDescription)"
            return false
        }
    }
}
