import SwiftUI
import UniformTypeIdentifiers

struct ChatView: View {
    @Bindable var chat: ChatState
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingDeletion: Conversation?
    @State private var importsImage = false
    @State private var attachmentTarget: UUID?
    @State private var importsDocument = false
    @State private var documentAttachmentTarget: UUID?
    @FocusState private var composerFocused: Bool
    @State private var pasteMonitor: Any?

    @Binding var showsSettings: Bool
    @Binding var showsKitsune: Bool
    @State private var editsAccent = false
    @State private var editsSearch = false
    @State private var searchToken = ""
    @State private var editsModels = false
    @State private var importsModel = false
    @State private var modelImportMessage: String?
    @State private var searchSettingMessage: String?
    @State private var pet = KitsunePet()
    @AppStorage("toriiAccentHex") private var accentHex = ""
    @AppStorage("toriiAccent") private var legacyAccent = ""
    private var accentSelection: AccentRGB {
        let legacy = ["Turquesa": "#30B0C7", "Índigo": "#5856D6", "Verde": "#34C759", "Rosa": "#FF375F"]
        return AccentRGB(accentHex) ?? legacy[legacyAccent].flatMap(AccentRGB.init) ?? .standard
    }
    private var accent: Color { accentSelection.color }
    @State private var createsProject = false
    @State private var projectName = ""
    @State private var pendingProjectDeletion: ChatProject?
    private struct Request: Identifiable {
        let id = UUID()
        let conversation: UUID
        let text: String?
        var preferScreen = false
    }
    private struct TerminalRequest: Identifiable {
        let request: Request
        let command: TerminalCommand
        var id: UUID { request.id }
    }
    @State private var terminalRequest: TerminalRequest?
    private struct LaunchRequest {
        enum Target {
            case app
            case link(URL, detail: String, result: String, button: String)
            case document(URL)
            case shortcut(URL, name: String)
            case macVersion
            case fastfetch
            case spotifyWrapped
        }

        let request: Request
        var app: DesktopApp?
        var target: Target = .app
        var rememberAs: String?

        var button: String {
            switch target {
            case .app: "Abrir \(app?.name ?? "app")"
            case .link(_, _, _, let button): button
            case .document: "Abrir documento"
            case .shortcut: "Ejecutar atajo"
            case .macVersion: "Abrir Terminal y consultar"
            case .fastfetch: "Abrir Terminal y mostrar Fastfetch"
            case .spotifyWrapped: "Abrir Spotify Wrapped"
            }
        }

        var confirmation: String {
            switch target {
            case .app:
                if let app, let rememberAs {
                    "Abriré «\(app.name)» y recordaré su ubicación cuando pidas «\(rememberAs)».\n\(app.url.path)"
                } else { "Torii abrirá «\(app?.name ?? "")» en este Mac." }
            case .link(let url, let detail, _, _): "\(detail)\n\(url.absoluteString)"
            case .document(let url): "Torii abrirá «\(url.lastPathComponent)» en \(app?.name ?? "la app elegida")."
            case .shortcut(_, let name):
                if let app { "Torii abrirá «\(app.name)» y pedirá a Atajos ejecutar «\(name)»." }
                else { "Torii pedirá a Atajos ejecutar «\(name)»." }
            case .macVersion: "Torii abrirá Terminal, ejecutará \(MacVersionQuery.command) por separado y mostrará el resultado aquí."
            case .fastfetch: "Torii abrirá Terminal, ejecutará Fastfetch por separado y convertirá su salida en una imagen para este chat."
            case .spotifyWrapped: "Torii abrirá Spotify Wrapped en el navegador. Spotify muestra tu lista anual si está disponible en tu cuenta."
            }
        }
    }
    private struct SourceRequest: Identifiable {
        let id: UUID
        let conversation: UUID
        let instruction: String
        let mode: SourceTask
        let reference: ChatTurn?
        let origin: ChatTurn?
        let image: ChatImage?
        let retryExtension: String?
        let retriesFile: Bool
        let codeFile: ChatCodeFile?
    }

    @State private var showsChatResources = false
    @State private var showsAllResources = false
    @AppStorage("toriiChatResourcesPinned") private var resourcesPinned = false
    @State private var sourceRequest: SourceRequest?
    @AppStorage(SourceFolderPreference.key) private var outputBookmark = Data()
    @State private var copiedPythonFile: URL?
    @State private var documentRequest: LaunchRequest?
    @State private var planningIn: UUID?
    @State private var captureRequest: Request?
    @State private var importAfterCapture: Request?
    @State private var pendingCaptureImport: Request?
    @State private var launchRequest: LaunchRequest?
    @State private var unresolvedApp: (name: String, request: Request)?

    private var petMood: KitsuneMood {
        if let generation = chat.generation {
            return generation.text.isEmpty ? .thinking : .responding
        }
        if sourceRequest != nil || planningIn != nil || chat.desktopActionID != nil { return .thinking }
        if scenePhase != .active { return .asleep }
        return composerFocused ? .listening : .resting
    }

    private var petActivity: String? {
        if sourceRequest != nil { return "Trabajando con un archivo" }
        if launchRequest != nil { return "Esperando confirmación" }
        if planningIn != nil || chat.desktopActionID != nil { return "Preparando una acción" }
        return nil
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 185, ideal: 225, max: 300)
        } detail: {
            HStack(spacing: 0) {
                conversationPane
                    .frame(minWidth: resourcesPinned ? 380 : 0, maxWidth: .infinity, maxHeight: .infinity)
                if resourcesPinned, let conversation = chat.selected {
                    chatResources(conversation)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
                        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(.primary.opacity(0.09)) }
                        .padding(.top, 12)
                        .padding(.trailing, 12)
                        .padding(.bottom, 12)
                        .frame(width: 262)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .background {
                Color(nsColor: .windowBackgroundColor).overlay(accent.opacity(0.035))
            }
            .navigationTitle(chat.selected?.title ?? "Chat")
            .toolbar {
                if let conversation = chat.selected {
                    ToolbarItem(placement: .primaryAction) {
                        resourcesButton(conversation)
                    }
                }
            }
        }
        .tint(accent)
        .onChange(of: showsKitsune, initial: true) { _, visible in
            pet.show(visible) { showsKitsune = false }
        }
        .onChange(of: petMood, initial: true) { _, state in pet.follow(state) }
        .onChange(of: petActivity, initial: true) { _, activity in pet.activity = activity }
        .onChange(of: showsSettings) { _, open in
            if !open {
                editsAccent = false
                editsSearch = false
                editsModels = false
                searchToken = ""
                searchSettingMessage = nil
            }
        }
        .onChange(of: chat.selectedID.flatMap { chat.notices[$0] }) { _, notice in
            if let notice,
               notice.hasPrefix("No ") || notice.hasPrefix("El modelo") || notice.hasPrefix("La solicitud") {
                pet.react(.confused)
            }
        }
        .onChange(of: chat.selectedID) {
            showsChatResources = false
            showsAllResources = false
        }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active { chat.refreshStatus() }
        }
        .onChange(of: composerFocused, initial: true) { _, focused in
            updatePasteMonitor(focused: focused)
        }
        .onDisappear {
            updatePasteMonitor(focused: false)
            pet.show(false) {}
        }
        .fileImporter(isPresented: $importsImage, allowedContentTypes: documentRequest == nil ? [.image] : [.item]) { result in
            if var document = documentRequest {
                documentRequest = nil
                switch result {
                case .success(let file):
                    document.target = .document(file)
                    launchRequest = document
                case .failure(let error):
                    chat.showNotice("No se pudo elegir el documento. \(error.localizedDescription)", in: document.request.conversation)
                }
                return
            }
            if let id = attachmentTarget, chat.attach(result, to: id),
               let text = pendingCaptureImport?.text {
                chat.completeDesktopRequest(in: id, original: text, replacement: "Describe esta captura.")
            }
            pendingCaptureImport = nil
            attachmentTarget = nil
        }
        .fileImporter(isPresented: $importsDocument, allowedContentTypes: [.item]) { result in
            guard let id = documentAttachmentTarget else { return }
            documentAttachmentTarget = nil
            Task { await chat.attachDocument(result, to: id) }
        }
        .sheet(item: $captureRequest, onDismiss: {
            if let request = importAfterCapture {
                importAfterCapture = nil
                documentRequest = nil
                pendingCaptureImport = request
                attachmentTarget = request.conversation
                importsImage = true
            }
        }) { request in
            WindowCapture(preferScreen: request.preferScreen) {
                chat.attachCapture(.success($0), to: request.conversation)
                if let text = request.text {
                    chat.completeDesktopRequest(in: request.conversation, original: text, replacement: "Describe esta captura.")
                }
                captureRequest = nil
            } onImport: {
                importAfterCapture = request
                captureRequest = nil
            }
            .tint(accent)
        }
        .sheet(item: $terminalRequest) { request in
            terminalConfirmation(request)
        }
        .alert("Confirmar acción", isPresented: Binding(
            get: { launchRequest != nil },
            set: { if !$0 { launchRequest = nil } }
        ), presenting: launchRequest) { launch in
            Button(launch.button) { openApp(launch) }
            Button("Cancelar", role: .cancel) {}
        } message: { launch in
            Text(launch.confirmation)
        }
        .alert("Nuevo proyecto", isPresented: $createsProject) {
            TextField("Nombre", text: $projectName)
            Button("Crear") { chat.createProject(named: projectName) }
                .disabled(projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancelar", role: .cancel) {}
        }
        .alert("Proyecto", isPresented: Binding(
            get: { chat.projectError != nil },
            set: { if !$0 { chat.dismissProjectError() } }
        )) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(chat.projectError ?? "")
        }
        .alert("¿Eliminar el proyecto vacío?", isPresented: Binding(
            get: { pendingProjectDeletion != nil },
            set: { if !$0 { pendingProjectDeletion = nil } }
        ), presenting: pendingProjectDeletion) { project in
            Button("Eliminar", role: .destructive) { chat.removeEmptyProject(project.id) }
            Button("Cancelar", role: .cancel) {}
        } message: { project in
            Text("Se eliminará «\(project.name)».")
        }
        .alert("¿Eliminar esta conversación?", isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { conversation in
            Button("Eliminar", role: .destructive) { chat.delete(conversation) }
            Button("Cancelar", role: .cancel) {}
        } message: { conversation in
            Text("Se eliminará «\(conversation.title)» de este Mac.")
        }
    }

    private var conversationPane: some View {
        VStack(spacing: 0) {
            if let conversation = chat.selected {
                detail(conversation).id(conversation.id)
            } else if let error = chat.archiveError {
                ContentUnavailableView("Historial no disponible", systemImage: "exclamationmark.folder",
                                       description: Text(error))
            } else {
                ContentUnavailableView("Selecciona un chat", systemImage: "bubble.left.and.bubble.right")
            }
            if let sourceRequest {
                let visible = sourceRequest.conversation == chat.selectedID
                sourceWork(sourceRequest)
                    .id(sourceRequest.id)
                    .frame(maxWidth: 760)
                    .padding(.horizontal, 24)
                    .padding(.bottom, visible ? 10 : 0)
                    .opacity(visible ? 1 : 0)
                    .frame(height: visible ? nil : 0)
                    .clipped()
                    .allowsHitTesting(visible)
                    .accessibilityHidden(!visible)
            }
            if let conversation = chat.selected {
                let active = chat.generation?.conversationID == conversation.id ? chat.generation : nil
                composer(conversation, status: chat.status, active: active)
                    .id(conversation.id)
                    .frame(maxWidth: 760)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 18)
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            Text("Torii")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 15)

            HStack(spacing: 6) {
                Button {
                    chat.newChat()
                    composerFocused = true
                } label: {
                    Label("Nuevo chat", systemImage: "square.and.pencil")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button {
                    projectName = ""
                    createsProject = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
                .accessibilityLabel("Nuevo proyecto")
                .help("Nuevo proyecto")
            }
            .controlSize(.large)
            .padding(.horizontal, 12)
            .disabled(chat.archiveError != nil)

            List(selection: $chat.selectedID) {
                if !chat.projects.isEmpty {
                    Section("Proyectos") {
                        ForEach(chat.projects) { project in
                            DisclosureGroup {
                                ForEach(chat.conversations.filter { $0.projectID == project.id }) { conversation in
                                    conversationRow(conversation)
                                }
                            } label: {
                                Label {
                                    Text(project.name).lineLimit(1)
                                } icon: {
                                    Image(systemName: "folder").foregroundStyle(accent)
                                }
                                    .contextMenu {
                                        Button("Nuevo chat en este proyecto") { chat.newChat(in: project.id) }
                                        Button("Eliminar proyecto vacío", role: .destructive) {
                                            pendingProjectDeletion = project
                                        }
                                        .disabled(chat.conversations.contains { $0.projectID == project.id })
                                    }
                            }
                        }
                    }
                }
                Section("Conversaciones") {
                    ForEach(chat.conversations.filter { $0.projectID == nil }) { conversation in
                        conversationRow(conversation)
                    }
                }
            }
            .listStyle(.sidebar)

            SystemConditionsView()
                .padding(.horizontal, 14)
                .padding(.bottom, 6)

            if let conversation = chat.selected {
                ContextMeter(chat: chat, conversation: conversation,
                             draft: chat.drafts[conversation.id] ?? ChatState.Draft(), isReady: chat.status.isReady)
                    .id(conversation.id)
                    .padding(.horizontal, 14)
            }

            Button {
                showsSettings.toggle()
            } label: {
                Label("Configuración", systemImage: "gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .popover(isPresented: $showsSettings, arrowEdge: .top) {
                settings
            }
        }
        .padding(.top, 8)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            if editsAccent {
                Button { editsAccent = false } label: {
                    Label("Configuración", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                AccentPicker(selection: Binding(
                    get: { accentSelection },
                    set: { accentHex = $0.hex }
                ))
            } else if editsModels {
                Button { editsModels = false } label: {
                    Label("Configuración", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                LocalModelSetup(chat: chat, importing: importsModel, importMessage: modelImportMessage,
                                importFolder: chooseModelFolder)
            } else if editsSearch {
                Button { editsSearch = false; searchToken = "" } label: {
                    Label("Configuración", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                Text("Brave Search").font(.headline)
                Text("Añade tu clave para buscar en la web. Torii usa Wikipedia cuando la clave está vacía.")
                    .font(.caption).foregroundStyle(.secondary)
                SecureField("Clave de Brave Search", text: $searchToken)
                HStack {
                    Button("Guardar") { updateSearchCredential(searchToken) }
                        .disabled(searchToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Quitar clave") { updateSearchCredential("") }
                }
                if let searchSettingMessage { Text(searchSettingMessage).font(.caption) }
            } else {
                Button { editsAccent = true } label: {
                    Label("Apariencia", systemImage: "paintpalette")
                }
                .buttonStyle(.borderless)
                Button { editsSearch = true } label: { Label("Búsqueda web", systemImage: "globe") }
                    .buttonStyle(.borderless)
                Button { editsModels = true } label: { Label("Modelos", systemImage: "cpu") }
                    .buttonStyle(.borderless)
                Toggle("Búsqueda automática", isOn: $chat.automaticWeb)
                    .toggleStyle(.switch).controlSize(.small)
                Toggle(isOn: $showsKitsune) {
                    Label("Mascota flotante", systemImage: "pawprint")
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                Divider()
                Text(chat.selected?.model.displayName ?? "Modelo local").font(.subheadline.weight(.medium))
                HStack(alignment: .top, spacing: 8) {
                    Label(chat.status.text, systemImage: chat.status.isReady ? "checkmark.circle" : "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Actualizar disponibilidad", systemImage: "arrow.clockwise", action: chat.refreshStatus)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Actualizar disponibilidad")
                }
            }
        }
        .frame(width: 270, height: 340, alignment: .topLeading)
        .padding(14)
        .tint(accent)
    }

    private func updateSearchCredential(_ token: String) {
        do {
            try SearchCredential.save(token)
            searchSettingMessage = token.isEmpty ? "Ahora Torii usa Wikipedia." : "Clave guardada en el Llavero."
            searchToken = ""
        } catch {
            searchSettingMessage = error.localizedDescription
        }
    }

    private func chooseModelFolder() {
        let panel = NSOpenPanel()
        panel.title = "Importar modelo MLX"
        panel.prompt = "Importar"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            importsModel = true
            modelImportMessage = nil
            editsModels = true
            showsSettings = true
            Task {
                defer { importsModel = false }
                do {
                    let model = try await Task.detached { try LocalModel.importFolder(url) }.value
                    try chat.addLocalModel(model)
                    modelImportMessage = "Se añadió \(model.name). Elígelo en el selector del chat."
                } catch {
                    modelImportMessage = error.localizedDescription
                }
            }
        }
    }

    private func conversationRow(_ conversation: Conversation) -> some View {
        HStack {
            Label {
                Text(conversation.title).lineLimit(1)
            } icon: {
                Image(systemName: "bubble.left").foregroundStyle(accent)
            }
            Spacer(minLength: 0)
            if chat.generation?.conversationID == conversation.id || sourceRequest?.conversation == conversation.id {
                ProgressView().controlSize(.small)
                    .accessibilityLabel("Generando respuesta")
            }
        }
        .tag(conversation.id)
        .contextMenu {
            if !chat.projects.isEmpty {
                Menu("Mover a") {
                    Button("Sin proyecto") { chat.move(conversation.id, to: nil) }
                        .disabled(conversation.projectID == nil)
                    ForEach(chat.projects) { project in
                        Button(project.name) { chat.move(conversation.id, to: project.id) }
                            .disabled(conversation.projectID == project.id)
                    }
                }
                .disabled(chat.generation?.conversationID == conversation.id || sourceRequest?.conversation == conversation.id)
            }
            Button("Eliminar conversación", role: .destructive) {
                pendingDeletion = conversation
            }
            .disabled(chat.generation?.conversationID == conversation.id || sourceRequest?.conversation == conversation.id)
        }
    }

    private func detail(_ conversation: Conversation) -> some View {
        let active = chat.generation?.conversationID == conversation.id ? chat.generation : nil

        return VStack(spacing: 0) {
            if conversation.turns.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "text.bubble.fill")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(accent)
                        .accessibilityHidden(true)
                    Text("¿Sobre qué conversamos?")
                        .font(.system(.largeTitle, design: .serif, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Conversación privada con el modelo de este Mac.")
                        .foregroundStyle(.secondary)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                transcript(conversation, active: active)
            }

        }
    }

    private func sourceWork(_ request: SourceRequest) -> some View {
        SourceWorkView(
            mode: request.mode, instruction: request.instruction, autoGenerate: true,
            reference: request.reference, origin: request.origin, image: request.image, turnID: request.id,
            retriesFile: request.retriesFile, retryExtension: request.retryExtension, codeFile: request.codeFile
        ) { file, bookmark in
            chat.finishSourceWork(in: request.conversation, turnID: request.id, file: file, bookmark: bookmark)
            sourceRequest = nil
        } onClose: {
            chat.finishSourceWork(in: request.conversation, turnID: request.id, file: nil, bookmark: nil)
            sourceRequest = nil
        } onAuthorize: { turnID, bookmark in
            chat.rememberSourceAccess(in: request.conversation, turnID: turnID, bookmark: bookmark)
        } onError: {
            pet.react(.confused)
        }
    }

    private func resourcesButton(_ conversation: Conversation) -> some View {
        Button("Archivos y fuentes", systemImage: resourcesPinned ? "tray.fill" : "tray") {
            if resourcesPinned {
                resourcesPinned = false
            } else {
                showsChatResources.toggle()
            }
        }
        .labelStyle(.iconOnly)
        .help(resourcesPinned ? "Ocultar Archivos y fuentes" : "Abrir Archivos y fuentes")
        .popover(isPresented: $showsChatResources, arrowEdge: .bottom) {
            chatResources(conversation)
                .frame(width: 275)
        }
    }

    private func chatResources(_ conversation: Conversation) -> some View {
        let images = Array(conversation.turns.reversed().filter { $0.image != nil })
        let results = conversation.savedResults
        let previewCount = 3
        let hasMore = images.count > previewCount || results.count > previewCount
        let pinLabel = resourcesPinned ? "Desfijar Archivos y fuentes" : "Fijar Archivos y fuentes"
        @ViewBuilder var resourceList: some View {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 11) {
                    Text("Resultados").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button(pinLabel, systemImage: resourcesPinned ? "pin.fill" : "pin") {
                        showsChatResources = false
                        resourcesPinned.toggle()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(pinLabel)
                    newResultMenu("Crear un resultado", iconOnly: true, in: conversation.id)
                }
                if results.isEmpty {
                    newResultMenu("Crear un resultado", iconOnly: false, in: conversation.id)
                        .foregroundStyle(.secondary)
                }
                ForEach(showsAllResources ? results : Array(results.prefix(previewCount))) { entry in
                    if let file = entry.savedFileLocation {
                        Link(destination: file) {
                            HStack(spacing: 9) {
                                Image(systemName: file.hasDirectoryPath ? "folder" : "doc.text")
                                    .foregroundStyle(accent)
                                    .frame(width: 17)
                                Text(file.lastPathComponent).lineLimit(1)
                            }
                            .foregroundStyle(.primary)
                            .font(.callout)
                        }
                        .help("Mostrar \(file.lastPathComponent) en Finder")
                        .environment(\.openURL, OpenURLAction { url in
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                            return .handled
                        })
                    }
                }
                Divider()
                HStack {
                    Text("Fuentes").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Añadir una fuente", systemImage: "plus") {
                        showsChatResources = false
                        documentRequest = nil
                        pendingCaptureImport = nil
                        attachmentTarget = conversation.id
                        importsImage = true
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(!chat.status.acceptsImages)
                    .help("Adjuntar una imagen")
                }
                if images.isEmpty {
                    Text("Aún no hay imágenes en este chat.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array((showsAllResources ? images : Array(images.prefix(previewCount))).enumerated()), id: \.element.id) { offset, turn in
                    if let image = turn.image {
                        Button {
                            chat.attach(image, to: conversation.id)
                            showsChatResources = false
                            composerFocused = true
                        } label: {
                            HStack(spacing: 9) {
                                attachmentThumbnail(image, size: 20)
                                Text(image.name).lineLimit(1)
                                Spacer()
                            }
                            .font(.callout)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Volver a adjuntar \(image.name), fuente \(offset + 1)")
                        .help("Volver a adjuntar esta imagen")
                    }
                }
                if hasMore {
                    Button(showsAllResources ? "Ver menos" : "Ver todo",
                           systemImage: showsAllResources ? "chevron.up" : "chevron.down") {
                        showsAllResources.toggle()
                    }
                    .font(.callout)
                    .buttonStyle(.borderless)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        return Group {
            if showsAllResources {
                ScrollView { resourceList }
                    .frame(height: min(400, 122 + CGFloat(results.count + images.count) * 31), alignment: .top)
            } else {
                resourceList.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func newResultMenu(_ title: String, iconOnly: Bool, in id: UUID) -> some View {
        Menu {
            Button("Crear carpeta", systemImage: "folder.badge.plus") { startResultDraft("Crea una carpeta llamada ", in: id) }
            Button("Crear archivo de texto", systemImage: "doc.badge.plus") { startResultDraft("Crea un archivo llamado ", in: id) }
            Button("Generar código", systemImage: "chevron.left.forwardslash.chevron.right") { startResultDraft("Crea un programa ", in: id) }
        } label: {
            if iconOnly { Image(systemName: "plus") }
            else { Text(title).font(.callout) }
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel(title)
    }

    private func startResultDraft(_ prefix: String, in id: UUID) {
        if chat.drafts[id]?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            chat.drafts[id, default: ChatState.Draft()].text = prefix
        }
        showsChatResources = false
        composerFocused = true
    }

    private func transcript(_ conversation: Conversation, active: ChatState.Generation?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(conversation.turns) { turn in
                        VStack(alignment: .leading, spacing: 16) {
                            VStack(alignment: .leading, spacing: 8) {
                                if let image = turn.image { imagePreview(image, height: 165) }
                                if let document = turn.document {
                                    Label(document.name, systemImage: "doc.text").font(.callout)
                                }
                                if !turn.prompt.isEmpty { Text(turn.prompt).textSelection(.enabled) }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .accessibilityElement(children: .contain)
                            .accessibilityLabel("Tú")

                            if turn.isDesktopAction == true && sourceRequest?.id != turn.id {
                                VStack(alignment: .leading, spacing: 8) {
                                    Label("Torii", systemImage: "macwindow")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    if let file = turn.savedFileLocation {
                                        savedFileLinks(file)
                                        if let note = turn.answer, note.starts(with: "Finder no pudo") {
                                            Text(note).font(.callout).foregroundStyle(.secondary)
                                        }
                                    } else {
                                        Text(turn.answer ?? (chat.desktopActionID == conversation.id && turn.id == conversation.turns.last?.id
                                             ? "Ejecutando acción…" : "El resultado de esta acción no se registró."))
                                            .textSelection(.enabled)
                                    }
                                    if let image = turn.resultImage { imagePreview(image, height: 265, width: 480) }
                                }
                            } else if turn.isDesktopAction != true, let claim = turn.reportedFileLocation {
                                Label("El guardado de «\(claim.lastPathComponent)» quedó sin confirmar.",
                                      systemImage: "exclamationmark.circle")
                                    .foregroundStyle(.secondary)
                            } else if let answer = turn.answer {
                                let oldLimitNotice = "\n\n[Respuesta detenida por el límite de generación de esta prueba.]"
                                let hasOldLimitNotice = answer.hasSuffix(oldLimitNotice)
                                response(hasOldLimitNotice ? String(answer.dropLast(oldLimitNotice.count)) : answer,
                                         model: turn.answeredBy ?? .system, sources: turn.webSources ?? [],
                                         reachedOutputLimit: turn.reachedOutputLimit == true || hasOldLimitNotice)
                            } else if let active, active.turnID == turn.id {
                                response(active.text, model: active.model)
                            }
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: 712)
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: conversation.turns.last?.id) { _, id in
                if id != nil { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: active?.text) { _, text in
                if text != nil { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    private func savedFileLinks(_ file: URL) -> some View {
        let directory = file.deletingLastPathComponent()
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text("Guardé")
                Link(destination: file) {
                    Label(file.lastPathComponent, systemImage: "arrow.up.right")
                        .labelStyle(.titleAndIcon)
                }
                .help("Mostrar \(file.lastPathComponent) en Finder")
                .environment(\.openURL, OpenURLAction { url in
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    return .handled
                })
            }
            if file.pathExtension.lowercased() == "py" {
                Button(copiedPythonFile == file ? "Comando copiado" : "Copiar comando de Python",
                       systemImage: "terminal") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    if pasteboard.setString(PythonLaunchCommand.forFile(file), forType: .string) {
                        copiedPythonFile = file
                    }
                }
                .buttonStyle(.borderless)
                .help("Copia el comando completo. Pégalo en Terminal tal como está.")
            }
            Link(directory.path(percentEncoded: false), destination: directory)
                .font(.callout)
                .help("Abrir la carpeta en Finder")
                .environment(\.openURL, OpenURLAction { url in
                    if !NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path(percentEncoded: false)) {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                    return .handled
                })
        }
    }

    private func response(_ text: String, model: ChatModel, sources: [ChatWebSource] = [],
                          reachedOutputLimit: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(model.displayName, systemImage: "cpu")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            if text.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Generando respuesta…").foregroundStyle(.secondary)
                }
            } else {
                MathResponse(text: text)
                if reachedOutputLimit {
                    Label("Se alcanzó el límite de esta respuesta.", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !sources.isEmpty {
                    Text("Fuentes consultadas").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(Array(sources.enumerated()), id: \.offset) { index, source in
                        Link("[\(index + 1)] \(source.title)", destination: source.url).font(.callout)
                    }
                }
            }
        }
    }

    private func composer(
        _ conversation: Conversation, status: ModelStatus, active: ChatState.Generation?
    ) -> some View {
        let id = conversation.id
        let draft = chat.drafts[id] ?? ChatState.Draft()
        return VStack(alignment: .leading, spacing: 9) {
            if let notice = chat.notices[id] {
                Label(notice, systemImage: "info.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if let unresolvedApp, unresolvedApp.request.conversation == id, unresolvedApp.request.text == draft.text {
                    Button("Elegir app…") { chooseApp(named: unresolvedApp.name, for: unresolvedApp.request) }
                        .buttonStyle(.borderless)
                }
            }

            if conversation.model.usesAgentTools && !status.isReady {
                HStack(spacing: 8) {
                    if status.isPreparing { ProgressView().controlSize(.small) }
                    Text(status.text).foregroundStyle(.secondary)
                    if !status.isPreparing {
                        Button("Reintentar", action: chat.refreshStatus).buttonStyle(.borderless)
                    }
                }
                .font(.caption)
            }

            if conversation.turns.last.map({ $0.answer == nil && $0.isDesktopAction != true }) == true, active == nil {
                Button("Reintentar último mensaje", systemImage: "arrow.clockwise") { chat.retry(in: id) }
                    .disabled(!status.isReady || chat.generation != nil)
            }

            VStack(alignment: .leading, spacing: 9) {
                if let document = draft.document {
                    HStack {
                        Label(document.name, systemImage: "doc.text").lineLimit(1)
                        if document.truncated { Text("Extracto").foregroundStyle(.secondary) }
                        Button("Quitar archivo", systemImage: "xmark.circle.fill") { chat.drafts[id]?.document = nil }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                    }.font(.callout)
                }
                if draft.researchesWeb {
                    HStack(spacing: 8) {
                        Image(systemName: "globe").foregroundStyle(accent).accessibilityHidden(true)
                        TextField("Términos de búsqueda (opcional)", text: Binding(
                            get: { chat.drafts[id]?.searchTerms ?? "" },
                            set: { chat.drafts[id, default: ChatState.Draft()].searchTerms = $0 }
                        ))
                        .textFieldStyle(.plain)
                        .help("Si lo dejas vacío, Torii busca el texto del mensaje.")
                    }
                    .font(.callout)
                }
                if let image = draft.image {
                    HStack(spacing: 9) {
                        attachmentThumbnail(image, size: 44)
                        Text(image.name).font(.callout).lineLimit(1)
                        Button {
                            chat.drafts[id]?.image = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .help("Quitar imagen")
                        .accessibilityLabel("Quitar imagen")
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                TextField("Escribe un mensaje…", text: Binding(
                    get: { chat.drafts[id]?.text ?? "" },
                    set: { chat.drafts[id, default: ChatState.Draft()].text = $0 }
                ), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .lineLimit(2...6)
                .focused($composerFocused)
                .onKeyPress(.return, phases: .down) { press in
                    let editor = NSApp.keyWindow?.firstResponder as? NSTextView
                    if editor?.hasMarkedText() == true { return .ignored }
                    if press.modifiers.contains(.shift) {
                        guard let editor else { return .ignored }
                        editor.insertText("\n", replacementRange: editor.selectedRange())
                        return .handled
                    }
                    submit(in: id)
                    return .handled
                }
                .padding(.horizontal, 5)

                HStack {
                    Button {
                        documentRequest = nil
                        pendingCaptureImport = nil
                        attachmentTarget = id
                        importsImage = true
                    } label: {
                        ViewThatFits(in: .horizontal) {
                            Label("Adjuntar imagen", systemImage: "paperclip").fixedSize()
                            Image(systemName: "paperclip")
                        }
                    }
                    .accessibilityLabel("Adjuntar imagen")
                    .disabled(!status.acceptsImages)
                    .help(status.acceptsImages ? "Adjuntar o sustituir la imagen. También puedes pegarla con ⌘V." : "El modelo seleccionado no admite adjuntos en este momento")

                    Button("Leer archivo", systemImage: "doc.badge.plus") {
                        documentAttachmentTarget = id
                        importsDocument = true
                    }
                    .labelStyle(.iconOnly)
                    .help("Leer un PDF con texto o un archivo UTF-8")

                    Button(draft.researchesWeb ? "Desactivar búsqueda web" : "Investigar en internet",
                           systemImage: draft.researchesWeb ? "globe.badge.chevron.backward" : "globe") {
                        chat.drafts[id, default: ChatState.Draft()].researchesWeb.toggle()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(draft.researchesWeb ? accent : .secondary)
                    .help("Envía solo la consulta a Wikipedia o al buscador Brave configurado")

                    Button {
                        captureRequest = Request(conversation: id, text: nil)
                    } label: {
                        Image(systemName: "macwindow.badge.plus")
                    }
                    .accessibilityLabel("Capturar pantalla o ventana")
                    .help("Elegir una pantalla o ventana para adjuntarla al chat")

                    Menu {
                        Button("Generar código", systemImage: "chevron.left.forwardslash.chevron.right") {
                            startSourceFromMenu(.create, in: id)
                        }
                        .disabled(!status.isReady || active != nil || chat.desktopActionID == id || sourceRequest != nil)
                        Button("Editar archivo de texto…", systemImage: "document") {
                            startSourceFromMenu(.edit, in: id)
                        }
                        .disabled(!status.isReady || active != nil || chat.desktopActionID == id || sourceRequest != nil)
                        Divider()
                        Button("Carpeta de guardado…", systemImage: "folder") {
                            SourceFolderPicker.present(
                                title: "Carpeta de guardado de Torii",
                                message: "Torii guardará aquí los programas futuros. Puedes cambiar esta ubicación desde este menú."
                            ) { folder in
                                do {
                                    outputBookmark = try SourceFolderPreference.bookmark(for: folder)
                                    chat.showNotice("Carpeta de guardado: \(folder.path(percentEncoded: false)).", in: id)
                                } catch {
                                    chat.showNotice("No se pudo recordar la carpeta. \(error.localizedDescription)", in: id)
                                }
                            }
                        }
                        if !outputBookmark.isEmpty {
                            Button("Preguntar dónde guardar") {
                                outputBookmark = Data()
                                chat.showNotice("Torii preguntará dónde guardar cada programa.", in: id)
                            }
                        }
                    } label: {
                        Image(systemName: "doc.badge.gearshape")
                    }
                    .accessibilityLabel("Código y archivos")
                    .help("Generar código o editar un archivo")

                    Spacer()
                    Picker("Modelo", selection: Binding(
                        get: { conversation.model },
                        set: { chat.selectModel($0, in: id) }
                    )) {
                        Text(ChatModel.system.displayName).tag(ChatModel.system)
                        Text(ChatModel.qwen.displayName).tag(ChatModel.qwen)
                        ForEach(chat.localModels, id: \.self) { profile in
                            Text(profile.name).help(profile.endpoint?.absoluteString ?? "Pesos MLX importados").tag(ChatModel.local(profile))
                        }
                    }
                    .disabled(chat.generation != nil)
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    .help("Modelo del chat")
                    if let active {
                        Button("Detener", systemImage: "stop.fill", action: chat.stop)
                            .disabled(active.stopping)
                    } else {
                        Button("Enviar", systemImage: "arrow.up") { submit(in: id) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderedProminent)
                            .keyboardShortcut(.return, modifiers: .command)
                            .disabled(planningIn != nil || sourceRequest != nil || chat.desktopActionID == id || (DesktopIntent(text: draft.text) == nil && SourceTask(prompt: draft.text) == nil && !ChatCodeFile.isSaveRequest(draft.text) && !FileCreation.isRequest(draft.text) && !chat.canSend(conversation)))
                            .help("Enviar (↩). Mayús+Enter para un salto de línea.")
                    }
                }
            }
            .padding(11)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15).strokeBorder(.quaternary)
                    .allowsHitTesting(false)
            }

            if chat.generation != nil, active == nil {
                Text("Hay una respuesta en curso en otro chat.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func updatePasteMonitor(focused: Bool) {
        if let pasteMonitor {
            NSEvent.removeMonitor(pasteMonitor)
            self.pasteMonitor = nil
        }
        guard focused else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.charactersIgnoringModifiers?.lowercased() == "v",
                  event.modifierFlags.contains(.command),
                  event.modifierFlags.intersection([.shift, .option, .control]).isEmpty,
                  let window = event.window, window === NSApp.keyWindow, window.attachedSheet == nil,
                  window.firstResponder is NSTextView, let id = chat.selectedID,
                  let image = ClipboardImage.read(from: .general) else { return event }
            switch image {
            case .success(let attachment) where chat.status.acceptsImages:
                chat.attach(attachment, to: id)
            case .success:
                chat.showNotice("El modelo local todavía no puede recibir imágenes.", in: id)
            case .failure(let error):
                chat.showNotice("No se pudo pegar la imagen. \(error.localizedDescription)", in: id)
            }
            return nil
        }
    }

    private func submit(in id: UUID) {
        guard chat.desktopActionID != id, chat.generation?.conversationID != id,
              planningIn == nil, sourceRequest == nil else { return }
        let draft = chat.drafts[id] ?? ChatState.Draft()
        guard let conversation = chat.conversations.first(where: { $0.id == id }) else { return }
        if draft.document != nil || draft.researchesWeb {
            chat.send(in: id)
            return
        }
        if let status = TerminalCommand.statusAnswer(to: draft.text, after: conversation.turns) {
            Task {
                await chat.performDesktopAction(in: id, original: draft.text) { status }
            }
            return
        }
        if draft.image == nil, FastfetchQuery.matches(draft.text) {
            if let terminal = resolve("Terminal", in: id) {
                launchRequest = LaunchRequest(request: Request(conversation: id, text: draft.text),
                                              app: terminal, target: .fastfetch)
            }
            return
        }
        if draft.image == nil, MacVersionQuery.asksForInstructions(draft.text) {
            chat.send(in: id, localAnswer: MacVersionQuery.guidance)
            return
        }
        let previous = conversation.turns.last
        if draft.image == nil, MacVersionQuery.requestsExecution(draft.text, previousPrompt: previous?.answer == nil ? nil : previous?.prompt) {
            if let terminal = resolve("Terminal", in: id) {
                launchRequest = LaunchRequest(request: Request(conversation: id, text: draft.text),
                                              app: terminal, target: .macVersion)
            }
            return
        }
        do {
            if draft.image == nil, let command = try TerminalCommand.requested(in: draft.text, after: conversation.turns) {
                terminalRequest = TerminalRequest(request: Request(conversation: id, text: draft.text), command: command)
                return
            }
            if let creation = try FileCreation.parse(draft.text) {
                createFile(creation, prompt: draft.text, in: id)
                return
            }
        } catch {
            chat.showNotice(error.localizedDescription, in: id)
            pet.react(.confused)
            return
        }
        if ChatCodeFile.isSaveRequest(draft.text) {
            if let codeFile = ChatCodeFile(answer: draft.text) ?? conversation.recentCodeFile {
                startSource(.create, instruction: draft.text, in: id, codeFile: codeFile)
            } else {
                chat.showNotice("Envía un solo bloque de código o describe el archivo que quieres generar.", in: id)
            }
            return
        }
        if let retry = conversation.sourceRetry(for: draft.text) {
            startSource(.edit, instruction: draft.text, in: id, retry: retry)
            return
        }
        let reference = conversation.sourceResult(for: draft.text)
        let mode = SourceTask(prompt: draft.text)
            ?? (reference != nil && SourceTask.requestedExtension(in: draft.text) != nil ? .edit : nil)
        if let mode {
            startSource(mode, instruction: draft.text, in: id)
            return
        }
        let intent = DesktopIntent(text: draft.text)
        let previousPrompt = previous?.prompt
        let spotifyContext = previousPrompt.map(SpotifyRequest.isMentioned(in:)) ?? false
        if draft.image == nil, chat.status.isReady,
           SpotifyRequest.isMentioned(in: draft.text) || (intent == nil && spotifyContext) {
            planningIn = id
            chat.showNotice("Interpretando tu solicitud…", in: id)
            Task {
                let interpreted = await DesktopInterpreter.interpretSpotify(draft.text, previous: previousPrompt)
                planningIn = nil
                chat.clearNotice(in: id)
                guard chat.selectedID == id, chat.drafts[id]?.text == draft.text,
                      chat.drafts[id]?.image == nil else { return }
                if let interpreted {
                    prepare(interpreted, for: Request(conversation: id, text: draft.text))
                } else {
                    chat.send(in: id)
                }
            }
            return
        }
        guard let intent else {
            chat.send(in: id)
            return
        }
        prepare(intent, for: Request(conversation: id, text: draft.text), automaticallyOpens: true)
    }

    private func createFile(_ creation: FileCreation, prompt: String, in id: UUID) {
        let home = FileManager.default.homeDirectory(forUser: NSUserName())
        let preferred = creation.directory.flatMap { location in
            if let home {
                switch location {
                case .desktopDirectory: return home.appending(path: "Desktop", directoryHint: .isDirectory)
                case .downloadsDirectory: return home.appending(path: "Downloads", directoryHint: .isDirectory)
                default: return home.appending(path: "Documents", directoryHint: .isDirectory)
                }
            }
            return FileManager.default.urls(for: location, in: .userDomainMask).first
        }
        let kind = creation.folder ? "carpeta" : "archivo"
        let color = creation.color.map { " con la etiqueta de color \($0.name)" } ?? ""
        SourceFolderPicker.present(title: "Crear \(kind)", message: "Autoriza la ubicación para crear «\(creation.name)»\(color).",
                                   initialFolder: preferred) { parent in
            guard let turnID = chat.beginSourceWork(in: id, prompt: prompt, image: nil) else { return }
            do {
                let result = try creation.create(in: parent, tagNames: NSWorkspace.shared.fileLabels)
                let note = result.colorApplied ? nil : "Finder no pudo aplicar el color. La carpeta sí se creó."
                chat.finishSourceWork(in: id, turnID: turnID, file: result.url,
                                      bookmark: try? SourceFolderPreference.bookmark(for: parent), message: note)
                if note != nil { pet.react(.confused) }
            } catch {
                chat.finishSourceWork(in: id, turnID: turnID, file: nil, bookmark: nil,
                                      message: "No se pudo crear «\(creation.name)». \(error.localizedDescription)")
                pet.react(.confused)
            }
        }
    }

    private func startSourceFromMenu(_ mode: SourceTask, in id: UUID) {
        let instruction = chat.drafts[id]?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if instruction.isEmpty {
            chat.drafts[id, default: ChatState.Draft()].text = mode == .create ? "Crea un programa " : "Edita el archivo "
            composerFocused = true
        } else {
            startSource(mode, instruction: instruction, in: id)
        }
    }

    private func startSource(
        _ mode: SourceTask, instruction: String, in id: UUID,
        retry: (reference: ChatTurn, fileExtension: String?)? = nil, codeFile: ChatCodeFile? = nil
    ) {
        guard let conversation = chat.conversations.first(where: { $0.id == id }), sourceRequest == nil else { return }
        let reference = retry?.reference ?? (mode == .edit ? conversation.sourceResult(for: instruction) : nil)
        let origin = reference.flatMap { conversation.sourceOrigin(for: $0) }
        let image = chat.drafts[id]?.image ?? reference?.image ?? origin?.image
        guard let turnID = chat.beginSourceWork(in: id, prompt: instruction, image: image) else { return }
        sourceRequest = SourceRequest(id: turnID, conversation: id, instruction: instruction, mode: mode,
                                      reference: reference, origin: origin, image: image,
                                      retryExtension: retry?.fileExtension, retriesFile: retry != nil,
                                      codeFile: codeFile)
    }

    private func prepare(_ intent: DesktopIntent, for request: Request, automaticallyOpens: Bool = false) {
        let id = request.conversation
        switch intent {
        case .capture(let screen):
            captureRequest = Request(conversation: id, text: request.text, preferScreen: screen)
        case .openApp(let name):
            unresolvedApp = nil
            if let conversation = chat.selected, conversation.model.usesAgentTools, chat.canSend(conversation) {
                chat.send(in: id)
                return
            }
            lookupApp(name, for: request) { app, ambiguous in
                if let app {
                    let launch = LaunchRequest(request: request, app: app)
                    if automaticallyOpens { openApp(launch) }
                    else { launchRequest = launch }
                } else {
                    unresolvedApp = (name, request)
                    showAppLookupFailure(name, ambiguous: ambiguous, in: id)
                }
            }
        case .findApp(let name):
            guard let text = request.text else { return }
            lookupApp(name, for: request) { app, ambiguous in
                let answer: String
                if let app {
                    answer = "Encontré «\(app.name)» en \(app.url.deletingLastPathComponent().path)."
                } else if ambiguous {
                    answer = "Encontré más de una aplicación llamada «\(name)». Usa «Abre \(name)» y elige la que quieres usar."
                } else {
                    answer = "No encontré «\(name)» en las ubicaciones que macOS me permite consultar. Puedes pedir «Abre \(name)» para elegir el archivo .app."
                }
                Task { await chat.performDesktopAction(in: id, original: text) { answer } }
            }
        case .spotify(let action):
            switch action {
            case .personalTop:
                chat.send(in: id, localAnswer: "Para leer tu ranking personal, Torii necesita que vincules tu cuenta de Spotify. Puedes abrir Spotify y consultar tu perfil. Si buscas la lista anual, pídeme que abra tu Spotify Wrapped.")
            case .wrapped(let year):
                if let year, year != Calendar.current.component(.year, from: .now) {
                    chat.send(in: id, localAnswer: "Busca «Tus canciones más escuchadas de \(year)» en Tu biblioteca de Spotify. Torii todavía no puede consultar tus playlists personales.")
                } else {
                    launchRequest = LaunchRequest(request: request, target: .spotifyWrapped)
                }
            case .search(let query, let playbackRequested):
                guard let app = resolve("Spotify", in: id), let url = SpotifyRequest.searchURL(for: query) else { return }
                let explanation = playbackRequested ? " Para reproducir, elige el artista o la canción en Spotify." : ""
                launchRequest = LaunchRequest(request: request, app: app, target: .link(
                    url, detail: "Torii buscará «\(query)» en Spotify.\(explanation)",
                    result: "Abrí la búsqueda de «\(query)» en Spotify.\(explanation)", button: "Buscar en Spotify"
                ))
            }
        case .search(let query, let browser, let site):
            if let app = resolve(browser, in: id) { prepareSearch(query, site: site, using: app, request: request) }
        case .openPage(let name, let destination):
            lookupApp(name, for: request) { app, ambiguous in
                guard let app else {
                    showAppLookupFailure(name, ambiguous: ambiguous, in: id)
                    return
                }
                if let url = WebDestination.url(for: destination) {
                    let launch = LaunchRequest(request: request, app: app, target: .link(
                        url, detail: "Torii abrirá «\(destination)» en \(app.name).",
                        result: "Abrí «\(destination)» en \(app.name).", button: "Abrir página"
                    ))
                    if automaticallyOpens { openApp(launch) }
                    else { launchRequest = launch }
                } else if destination.contains("://") {
                    chat.showNotice("Solo puedo abrir direcciones web HTTP o HTTPS válidas.", in: id)
                } else {
                    prepareSearch(destination, site: .google, using: app, request: request)
                }
            }
        case .openDocument(let name, let document):
            guard let app = resolve(name, in: id) else { return }
            if !document.isEmpty { chat.showNotice("Selecciona «\(document)» para abrirlo en \(app.name).", in: id) }
            documentRequest = LaunchRequest(request: request, app: app)
            importsImage = true
        case .runShortcut(let name, let shortcut):
            let app = name.flatMap { resolve($0, in: id) }
            guard name == nil || app != nil, let url = shortcutURL(named: shortcut) else { return }
            launchRequest = LaunchRequest(request: request, app: app, target: .shortcut(url, name: shortcut))
        case .useApp(let name, let instruction):
            if ["moon", "moon eda"].contains(name.lowercased()), chat.selected?.model.usesAgentTools == true {
                chat.send(in: id)
                return
            }
            guard resolve(name, in: id) != nil else { return }
            planningIn = id
            chat.showNotice("Interpretando qué hacer en \(name)…", in: id)
            Task {
                let interpreted = await DesktopInterpreter.interpret(instruction, app: name)
                planningIn = nil
                guard chat.selectedID == id, chat.drafts[id]?.text == request.text else {
                    chat.clearNotice(in: id)
                    return
                }
                if let interpreted {
                    chat.clearNotice(in: id)
                    prepare(interpreted, for: request)
                } else {
                    chat.showNotice("Todavía no puedo hacer «\(instruction)» dentro de \(name). Puedo abrir enlaces o archivos, buscar en la web o ejecutar un atajo que ya tengas en macOS.", in: id)
                }
            }
        }
    }

    private func lookupApp(_ name: String, for request: Request, completion: @escaping (DesktopApp?, Bool) -> Void) {
        if let app = DesktopApp.resolve(name) {
            completion(app, false)
            return
        }
        let id = request.conversation
        planningIn = id
        chat.showNotice("Buscando «\(name)» en este Mac…", in: id)
        Task {
            let urls = await Task.detached { DesktopApp.indexedAppURLs(named: name) }.value
            planningIn = nil
            chat.clearNotice(in: id)
            guard chat.selectedID == id, chat.drafts[id]?.text == request.text else { return }
            let candidates = Set(urls).compactMap { try? DesktopApp.selected(at: $0) }
            completion(candidates.count == 1 ? candidates.first : nil, candidates.count > 1)
        }
    }

    private func showAppLookupFailure(_ name: String, ambiguous: Bool, in id: UUID) {
        chat.showNotice(ambiguous
            ? "Encontré más de una app llamada «\(name)»."
            : "No encontré «\(name)» en las ubicaciones que macOS me permite consultar.", in: id)
    }

    private func chooseApp(named name: String, for request: Request) {
        let panel = NSOpenPanel()
        panel.message = "Elige el archivo .app para «\(name)»."
        panel.prompt = "Elegir app"
        panel.allowedContentTypes = [.applicationBundle]
        panel.treatsFilePackagesAsDirectories = false
        planningIn = request.conversation
        panel.begin { response in
            planningIn = nil
            guard response == .OK, let url = panel.url,
                  chat.selectedID == request.conversation,
                  chat.drafts[request.conversation]?.text == request.text else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let app = try DesktopApp.selected(at: url)
                launchRequest = LaunchRequest(request: request, app: app, rememberAs: name)
            } catch {
                chat.showNotice(error.localizedDescription, in: request.conversation)
            }
        }
    }

    private func resolve(_ name: String, in id: UUID) -> DesktopApp? {
        if let app = DesktopApp.resolve(name) { return app }
        chat.showNotice("No encontré «\(name)». Usa el nombre de la app tal como aparece en Aplicaciones.", in: id)
        return nil
    }

    private func prepareSearch(_ query: String, site: SearchSite, using app: DesktopApp, request: Request) {
        guard !query.isEmpty, query.count <= 500, let url = site.url(for: query) else {
            chat.showNotice("La búsqueda necesita una consulta de hasta 500 caracteres.", in: request.conversation)
            return
        }
        launchRequest = LaunchRequest(request: request, app: app, target: .link(
            url, detail: "Torii buscará «\(query)» en \(site.title) usando \(app.name).",
            result: "Abrí en \(app.name) la búsqueda de \(site.title) «\(query)».", button: "Buscar en \(app.name)"
        ))
    }

    private func terminalConfirmation(_ request: TerminalRequest) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Ejecutar comandos en Terminal").font(.headline)
            Text("Torii usará la pestaña activa de Terminal si está libre. Los comandos empezarán en tu carpeta de inicio con \(request.command.shell).")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView([.horizontal, .vertical]) {
                Text(verbatim: request.command.text)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 190)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { terminalRequest = nil }
                Button("Ejecutar en Terminal") {
                    terminalRequest = nil
                    runTerminal(request)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 600)
        .tint(accent)
    }

    private func runTerminal(_ pending: TerminalRequest) {
        guard let prompt = pending.request.text, chat.drafts[pending.request.conversation]?.text == prompt else { return }
        Task {
            await chat.performDesktopAction(in: pending.request.conversation, original: prompt) {
                do {
                    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
                        return "No encontré la app Terminal."
                    }
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = true
                    _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
                    try await Task.detached { try pending.command.dispatch() }.value
                    return TerminalCommand.submittedMessage
                } catch {
                    return "\(TerminalCommand.failurePrefix) \(error.localizedDescription)"
                }
            }
        }
    }

    private func openApp(_ launch: LaunchRequest) {
        guard let text = launch.request.text else { return }
        if case .fastfetch = launch.target, let terminal = launch.app {
            Task {
                await chat.performDesktopAction(in: launch.request.conversation, original: text, reporting: {
                    do {
                        let config = NSWorkspace.OpenConfiguration()
                        config.activates = true
                        _ = try await NSWorkspace.shared.openApplication(at: terminal.url, configuration: config)
                    } catch {
                        return ("No pude abrir Terminal. \(error.localizedDescription)", nil)
                    }
                    do {
                        let output = try await Task.detached { try FastfetchQuery.read() }.value
                        let image = try fastfetchImage(output)
                        return ("Abrí Terminal. Esta imagen muestra la salida de Fastfetch ejecutado desde Torii.", image)
                    } catch {
                        return ("Abrí Terminal. \(error.localizedDescription)", nil)
                    }
                })
            }
            return
        }
        Task {
            await chat.performDesktopAction(in: launch.request.conversation, original: text) {
                let workspace = NSWorkspace.shared
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                do {
                    if case .spotifyWrapped = launch.target {
                        return workspace.open(SpotifyRequest.wrappedURL)
                            ? "Abrí Spotify Wrapped. En Spotify, busca la playlist «Tus canciones más escuchadas» de tu cuenta."
                            : "No pude abrir Spotify Wrapped. Puedes entrar desde spotify.com/wrapped."
                    }
                    if case .shortcut(let url, let name) = launch.target {
                        if let app = launch.app {
                            _ = try await workspace.openApplication(at: app.url, configuration: config)
                        }
                        guard workspace.open(url) else { return "macOS no pudo abrir Atajos." }
                        return "Pedí a Atajos ejecutar «\(name)»."
                    }
                    guard let app = launch.app else { return "No hay una app para esta acción." }
                    let accessed = app.url.startAccessingSecurityScopedResource()
                    defer { if accessed { app.url.stopAccessingSecurityScopedResource() } }
                    switch launch.target {
                    case .app:
                        _ = try await workspace.openApplication(at: app.url, configuration: config)
                        if let name = launch.rememberAs {
                            do { try DesktopApp.remember(app.url, as: name) }
                            catch { return "Abrí «\(app.name)». No pude recordar su ubicación: \(error.localizedDescription)" }
                        }
                        return "Abrí «\(app.name)»."
                    case .macVersion:
                        _ = try await workspace.openApplication(at: app.url, configuration: config)
                        do {
                            let version = try await Task.detached { try MacVersionQuery.read() }.value
                            return "Abrí Terminal. Ejecuté \(MacVersionQuery.command) desde Torii y obtuve macOS \(version)."
                        } catch {
                            return "Abrí Terminal, pero Torii no pudo consultar la versión. \(MacVersionQuery.guidance)"
                        }
                    case .link(let url, _, let result, _):
                        _ = try await workspace.open([url], withApplicationAt: app.url, configuration: config)
                        return result
                    case .document(let url):
                        let accessed = url.startAccessingSecurityScopedResource()
                        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                        _ = try await workspace.open([url], withApplicationAt: app.url, configuration: config)
                        return "Abrí «\(url.lastPathComponent)» en \(app.name)."
                    case .shortcut:
                        return "No se pudo preparar el atajo."
                    case .fastfetch:
                        return "No se pudo preparar Fastfetch."
                    case .spotifyWrapped:
                        return "No se pudo abrir Spotify Wrapped."
                    }
                } catch {
                    return "No se pudo completar la acción. \(error.localizedDescription)"
                }
            }
        }
    }

    private func fastfetchImage(_ output: String) throws -> ChatImage {
        let content = VStack(alignment: .leading, spacing: 11) {
            Label("Fastfetch", systemImage: "terminal")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color(red: 0.57, green: 0.86, blue: 0.75))
            Text(verbatim: output)
                .font(.system(size: 13, design: .monospaced))
                .lineSpacing(4)
                .foregroundStyle(.white)
        }
        .padding(17)
        .background(Color(red: 0.08, green: 0.10, blue: 0.12))
        let renderer = ImageRenderer(content: content)
        renderer.proposedSize = ProposedViewSize(width: 440, height: nil)
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw ChatError("No pude preparar la imagen de Fastfetch.") }
        return try ChatImage(image: image, name: "Resultado de Fastfetch")
    }

    @ViewBuilder
    private func attachmentThumbnail(_ image: ChatImage, size: CGFloat) -> some View {
        if let preview = NSImage(data: image.jpeg) {
            Image(nsImage: preview)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityLabel("Imagen adjunta, \(image.name)")
        } else {
            Image(systemName: "photo")
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func imagePreview(_ image: ChatImage, height: CGFloat, width: CGFloat = 275) -> some View {
        if let thumbnail = NSImage(data: image.jpeg) {
            Image(nsImage: thumbnail)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: width, maxHeight: height)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel("Imagen adjunta, \(image.name)")
        } else {
            Label(image.name, systemImage: "photo")
        }
    }
}


private struct LocalModelSetup: View {
    let chat: ChatState
    let importing: Bool
    let importMessage: String?
    let importFolder: () -> Void
    @State private var pendingRemoval: LocalModel?
    @State private var removalError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Modelos locales").font(.headline)
            Text("Elige una carpeta MLX con los pesos y el tokenizador.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Importar carpeta MLX…", action: importFolder)
                    .disabled(importing)
                if importing { ProgressView().controlSize(.small).accessibilityLabel("Copiando pesos MLX") }
            }
            if let importMessage {
                Text(importMessage).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Label("\(ChatModel.qwen.displayName) integrado", systemImage: "cpu")
                .font(.caption).foregroundStyle(.secondary)
            if !chat.localModels.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(chat.localModels, id: \.self) { model in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(model.name).lineLimit(2)
                                if let id = model.importID {
                                    Text("Copia importada · \(id.uuidString.prefix(8))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Button("Quitar", systemImage: "trash") { pendingRemoval = model }
                                    .controlSize(.small)
                                    .accessibilityLabel("Quitar \(model.name)")
                                    .help("Quitar del selector")
                                    .disabled(importing || chat.generation != nil)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 200)
            }
            if let removalError {
                Text(removalError).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert("¿Quitar modelo?", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { model in
            Button("Quitar", role: .destructive) {
                do {
                    try chat.removeLocalModel(model)
                    removalError = nil
                } catch {
                    removalError = error.localizedDescription
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { model in
            Text(model.importID == nil
                 ? "Se quitará «\(model.name)» del selector. Conservarás tus chats."
                 : "Se quitará «\(model.name)» del selector y se eliminará la copia de sus pesos en Torii. Conservarás la carpeta original y tus chats.")
        }
    }
}

private struct ContextMeter: View {
    struct Input: Equatable {
        let model: ChatModel
        let turns: [ChatTurn]
        let draft: ChatState.Draft
        let enabled: Bool
    }

    let chat: ChatState
    let conversation: Conversation
    let draft: ChatState.Draft
    let isReady: Bool
    @State private var measured: ContextUsage?
    @State private var measuredInput: Input?

    var body: some View {
        let input = Input(model: conversation.model, turns: conversation.turns, draft: draft, enabled: isReady)
        let latest = conversation.turns.last { $0.answeredBy == conversation.model && $0.contextUsage != nil }
        let current = measuredInput == input ? measured : nil
        let usage = current ?? latest?.contextUsage
        let title = if current == nil {
            "Contexto del último turno"
        } else if draft == ChatState.Draft() {
            "Contexto"
        } else {
            "Contexto con borrador"
        }
        let percentage = usage.map {
            $0.fraction.formatted(.percent.precision(.fractionLength(conversation.model.usesAgentTools ? 1 : 0)))
        }
        let summary = if let usage, let percentage {
            "\(percentage), \(usage.tokens) de \(usage.limit) tokens"
        } else {
            input.enabled && measuredInput != input ? "Calculando…" : "Sin medición"
        }

        HStack(spacing: 8) {
            ZStack {
                Circle().strokeBorder(.quaternary, lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: min(1, max(0, usage?.fraction ?? 0)))
                    .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(1.25)
                Text(percentage ?? "–")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(4)
            }
            .frame(width: 38, height: 38)
            Text("Contexto").font(.callout)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("\(title) · \(summary)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(usage == nil ? "Contexto" : title)
        .accessibilityValue(summary)
        .task(id: input) {
            guard input.enabled else { return }
            do {
                try await Task.sleep(for: .milliseconds(230))
                let result = try await chat.localContext(for: conversation, draft: draft)
                try Task.checkCancellation()
                measured = result
                measuredInput = input
            } catch {
                if !Task.isCancelled {
                    measured = nil
                    measuredInput = input
                }
            }
        }
    }
}
