import Foundation
import Observation

@MainActor
@Observable
final class ChatState {
    struct Draft: Equatable {
        var text = ""
        var image: ChatImage?
    }

    struct Generation {
        let conversationID: UUID
        let turnID: UUID
        var text = ""
        var stopping = false
    }

    private(set) var projects: [ChatProject] = []
    private(set) var projectError: String?
    private(set) var conversations: [Conversation] = []
    var selectedID: UUID?
    var drafts: [UUID: Draft] = [:]
    private(set) var generation: Generation?
    private(set) var desktopActionID: UUID?
    private(set) var notices: [UUID: String] = [:]
    private(set) var archiveError: String?
    private(set) var status = ModelStatus(text: "Comprobando disponibilidad…")

    private let archive: ChatArchive
    private let inference: any ChatInference
    private var task: Task<Void, Never>?

    init(archive: ChatArchive = .local, inference: any ChatInference = AppleChatModels()) {
        self.archive = archive
        self.inference = inference
        do {
            projects = try archive.loadProjects()
            conversations = try archive.load().map { stored in
                var local = stored
                local.model = .system
                return local
            }
            selectedID = conversations.first?.id
            if selectedID == nil { newChat() }
        } catch {
            archiveError = "No se pudo abrir el historial. Los archivos siguen en su carpeta de datos. \(error.localizedDescription)"
        }
        refreshStatus()
    }

    var selected: Conversation? { conversations.first { $0.id == selectedID } }

    func refreshStatus() {
        status = inference.status()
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
        let turn = text.isEmpty && draft.image == nil ? nil : ChatTurn(prompt: text, image: draft.image)
        return try await inference.localContext(history: conversation.turns, draft: turn)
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
        let outcome = await operation()
        guard var saved = conversations.first(where: { $0.id == id }),
              let index = saved.turns.firstIndex(where: { $0.id == turn.id }) else { return }
        saved.turns[index].answer = outcome
        saved.turns[index].savedFileURL = savedFileURL
        _ = commit(saved, keepOnFailure: true)
    }

    func canSend(_ conversation: Conversation) -> Bool {
        let draft = drafts[conversation.id] ?? Draft()
        guard generation == nil, desktopActionID != conversation.id, status.isReady else { return false }
        if !status.acceptsImages && draft.image != nil { return false }
        return !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.image != nil
    }

    func send(in id: UUID) {
        guard var conversation = conversations.first(where: { $0.id == id }),
              canSend(conversation), let draft = drafts[id] else { return }
        let turn = ChatTurn(prompt: draft.text.trimmingCharacters(in: .whitespacesAndNewlines), image: draft.image)
        conversation.turns.append(turn)
        conversation.updated = .now
        guard commit(conversation) else { return }
        drafts.removeValue(forKey: id)
        generate(turn, in: conversation)
    }

    func retry(in id: UUID) {
        guard generation == nil, desktopActionID != id, let conversation = conversations.first(where: { $0.id == id }),
              status.isReady,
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
        generation = Generation(conversationID: id, turnID: turn.id)
        task = Task {
            defer {
                generation = nil
                task = nil
                refreshStatus()
            }

            do {
                let reply = try await inference.generate(
                    history: Array(conversation.turns.dropLast()), turn: turn
                ) { snapshot in
                    generation?.text = snapshot
                }
                try Task.checkCancellation()
                var updated = conversation
                updated.turns[updated.turns.count - 1].answer = reply.text
                updated.turns[updated.turns.count - 1].contextUsage = reply.context
                updated.turns[updated.turns.count - 1].answeredBy = .system
                updated.updated = .now
                _ = commit(updated, keepOnFailure: true)
            } catch {
                notices[id] = Task.isCancelled
                    ? "Respuesta detenida. Puedes reintentar el mensaje."
                    : error.localizedDescription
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
