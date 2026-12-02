import SwiftUI
import UniformTypeIdentifiers

struct ChatView: View {
    @Bindable var chat: ChatState
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingDeletion: Conversation?
    @State private var importsImage = false
    @State private var attachmentTarget: UUID?
    @FocusState private var composerFocused: Bool
    @State private var pasteMonitor: Any?

    @Binding var showsAppearance: Bool
    @Binding var showsKitsune: Bool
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
    private struct LaunchRequest {
        enum Target {
            case app
            case link(URL, detail: String, result: String, button: String)
            case document(URL)
            case shortcut(URL, name: String)
        }

        let request: Request
        var app: DesktopApp?
        var target: Target = .app

        var button: String {
            switch target {
            case .app: "Abrir \(app?.name ?? "app")"
            case .link(_, _, _, let button): button
            case .document: "Abrir documento"
            case .shortcut: "Ejecutar atajo"
            }
        }

        var confirmation: String {
            switch target {
            case .app: "Torii abrirá «\(app?.name ?? "")» en este Mac."
            case .link(let url, let detail, _, _): "\(detail)\n\(url.absoluteString)"
            case .document(let url): "Torii abrirá «\(url.lastPathComponent)» en \(app?.name ?? "la app elegida")."
            case .shortcut(_, let name):
                if let app { "Torii abrirá «\(app.name)» y pedirá a Atajos ejecutar «\(name)»." }
                else { "Torii pedirá a Atajos ejecutar «\(name)»." }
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

    private var petMood: KitsuneMood {
        if let generation = chat.generation {
            return generation.text.isEmpty ? .thinking : .responding
        }
        if sourceRequest != nil || planningIn != nil || chat.desktopActionID != nil { return .thinking }
        if scenePhase != .active { return .asleep }
        return composerFocused ? .listening : .resting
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
        }
        .tint(accent)
        .onChange(of: showsKitsune, initial: true) { _, visible in
            pet.show(visible) { showsKitsune = false }
        }
        .onChange(of: petMood, initial: true) { _, state in pet.follow(state) }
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

            if let conversation = chat.selected {
                ContextMeter(chat: chat, conversation: conversation,
                             draft: chat.drafts[conversation.id] ?? ChatState.Draft(), isReady: chat.status.isReady)
                    .id(conversation.id)
                    .padding(.horizontal, 14)
            }

            Button {
                showsAppearance.toggle()
            } label: {
                Label("Apariencia", systemImage: "paintpalette")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .popover(isPresented: $showsAppearance, arrowEdge: .top) {
                AccentPicker(selection: Binding(
                    get: { accentSelection },
                    set: { accentHex = $0.hex }
                ))
                .tint(accent)
            }
        }
        .padding(.top, 8)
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
        let status = chat.status
        let active = chat.generation?.conversationID == conversation.id ? chat.generation : nil

        return VStack(spacing: 0) {
            header(status: status, conversation: conversation)
            Divider()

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

    private func header(status: ModelStatus, conversation: Conversation) -> some View {
        HStack(spacing: 11) {
            Spacer()
            Label(status.text, systemImage: status.isReady ? "checkmark.circle" : "exclamationmark.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(status.text)
            Button("Archivos y fuentes", systemImage: resourcesPinned ? "tray.fill" : "tray") {
                if resourcesPinned {
                    resourcesPinned = false
                } else {
                    showsChatResources.toggle()
                }
            }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help(resourcesPinned ? "Ocultar Archivos y fuentes" : "Abrir Archivos y fuentes")
                .popover(isPresented: $showsChatResources, arrowEdge: .top) {
                    chatResources(conversation)
                        .frame(width: 275)
                }
            Button(action: chat.refreshStatus) { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Actualizar disponibilidad")
                .accessibilityLabel("Actualizar disponibilidad")
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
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
                                }
                            } else if turn.isDesktopAction != true, let claim = turn.reportedFileLocation {
                                Label("El guardado de «\(claim.lastPathComponent)» quedó sin confirmar.",
                                      systemImage: "exclamationmark.circle")
                                    .foregroundStyle(.secondary)
                            } else if let answer = turn.answer {
                                response(answer, model: turn.answeredBy ?? .system)
                            } else if let active, active.turnID == turn.id {
                                response(active.text, model: .system)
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

    private func response(_ text: String, model: ChatModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(model == .system ? "Modelo local" : "Modelo anterior", systemImage: "cpu")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            if text.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("Generando respuesta…").foregroundStyle(.secondary)
                }
            } else {
                Text(text).lineSpacing(4).textSelection(.enabled)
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
            }

            if conversation.turns.last.map({ $0.answer == nil && $0.isDesktopAction != true }) == true, active == nil {
                Button("Reintentar último mensaje", systemImage: "arrow.clockwise") { chat.retry(in: id) }
                    .disabled(!status.isReady || chat.generation != nil)
            }

            VStack(alignment: .leading, spacing: 9) {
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

                    Button {
                        captureRequest = Request(conversation: id, text: nil)
                    } label: {
                        Image(systemName: "macwindow.badge.plus")
                    }
                    .accessibilityLabel("Capturar ventana")
                    .help("Capturar una ventana como adjunto")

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
                    Picker("Modelo", selection: Binding.constant(ChatModel.system)) {
                        Text("Modelo local").tag(ChatModel.system)
                    }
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
        do {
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
        guard let intent = DesktopIntent(text: draft.text) else {
            chat.send(in: id)
            return
        }
        prepare(intent, for: Request(conversation: id, text: draft.text))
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

    private func prepare(_ intent: DesktopIntent, for request: Request) {
        let id = request.conversation
        switch intent {
        case .capture(let screen):
            captureRequest = Request(conversation: id, text: request.text, preferScreen: screen)
        case .openApp(let name):
            if let app = resolve(name, in: id) { launchRequest = LaunchRequest(request: request, app: app) }
        case .search(let query, let browser, let site):
            if let app = resolve(browser, in: id) { prepareSearch(query, site: site, using: app, request: request) }
        case .openPage(let name, let destination):
            guard let app = resolve(name, in: id) else { return }
            if let url = WebDestination.url(for: destination) {
                launchRequest = LaunchRequest(request: request, app: app, target: .link(
                    url, detail: "Torii abrirá «\(destination)» en \(app.name).",
                    result: "Abrí «\(destination)» en \(app.name).", button: "Abrir página"
                ))
            } else if destination.contains("://") {
                chat.showNotice("Solo puedo abrir direcciones web HTTP o HTTPS válidas.", in: id)
            } else {
                prepareSearch(destination, site: .google, using: app, request: request)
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

    private func openApp(_ launch: LaunchRequest) {
        guard let text = launch.request.text else { return }
        Task {
            await chat.performDesktopAction(in: launch.request.conversation, original: text) {
                let workspace = NSWorkspace.shared
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                do {
                    if case .shortcut(let url, let name) = launch.target {
                        if let app = launch.app {
                            _ = try await workspace.openApplication(at: app.url, configuration: config)
                        }
                        guard workspace.open(url) else { return "macOS no pudo abrir Atajos." }
                        return "Pedí a Atajos ejecutar «\(name)»."
                    }
                    guard let app = launch.app else { return "No hay una app para esta acción." }
                    switch launch.target {
                    case .app:
                        _ = try await workspace.openApplication(at: app.url, configuration: config)
                        return "Abrí «\(app.name)»."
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
                    }
                } catch {
                    return "No se pudo completar la acción. \(error.localizedDescription)"
                }
            }
        }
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
    private func imagePreview(_ image: ChatImage, height: CGFloat) -> some View {
        if let thumbnail = NSImage(data: image.jpeg) {
            Image(nsImage: thumbnail)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 275, maxHeight: height)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel("Imagen adjunta, \(image.name)")
        } else {
            Label(image.name, systemImage: "photo")
        }
    }
}


private struct ContextMeter: View {
    struct Input: Equatable {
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
        let input = Input(turns: conversation.turns, draft: draft, enabled: isReady)
        let latest = conversation.turns.last { $0.answeredBy == .system && $0.contextUsage != nil }
        let current = measuredInput == input ? measured : nil
        let usage = current ?? latest?.contextUsage
        let title = if current == nil {
            "Contexto del último turno"
        } else if draft == ChatState.Draft() {
            "Contexto"
        } else {
            "Contexto con borrador"
        }
        let percentage = usage?.fraction.formatted(.percent.precision(.fractionLength(0)))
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
