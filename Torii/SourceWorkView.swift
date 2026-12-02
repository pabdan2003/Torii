import SwiftUI
import UniformTypeIdentifiers

struct SourceWorkView: View {
    let mode: SourceTask
    let autoGenerate: Bool
    let reference: ChatTurn?
    let origin: ChatTurn?
    let image: ChatImage?
    let assetBaseName: String
    let retriesFile: Bool
    let retryExtension: String?
    let codeFile: ChatCodeFile?
    let onSave: (URL, Data?) -> Void
    let onClose: () -> Void
    let onAuthorize: (UUID, Data) -> Void
    let onError: () -> Void
    @State private var instruction: String
    @State private var original: SourceSnapshot?
    @State private var retryAccess: URL?
    @State private var regeneratedFile: URL?
    @State private var conversion = false
    @State private var destination: SourceDestination?
    @State private var proposed: String?
    @State private var filename = "programa.txt"
    @State private var confirming = false
    @AppStorage(SourceFolderPreference.key) private var outputBookmark = Data()
    @State private var selecting = false
    @State private var exporting = false
    @State private var operation: Task<Void, Never>?
    @State private var error: String?

    init(
        mode: SourceTask, instruction: String, autoGenerate: Bool, reference: ChatTurn?, origin: ChatTurn?,
        image: ChatImage?, turnID: UUID, retriesFile: Bool, retryExtension: String?, codeFile: ChatCodeFile?,
        onSave: @escaping (URL, Data?) -> Void,
        onClose: @escaping () -> Void, onAuthorize: @escaping (UUID, Data) -> Void,
        onError: @escaping () -> Void
    ) {
        self.mode = mode
        self.autoGenerate = autoGenerate
        self.reference = reference
        self.origin = origin
        self.image = image
        self.retriesFile = retriesFile
        self.retryExtension = retryExtension
        self.codeFile = codeFile
        self.assetBaseName = "imagen-\(turnID.uuidString.prefix(8).lowercased())"
        _instruction = State(initialValue: instruction)
        self.onSave = onSave
        self.onClose = onClose
        self.onAuthorize = onAuthorize
        self.onError = onError
    }

    private var nativeTk: Bool { SourceTask.requestsTkinter(in: instruction) }
    private var assetName: String { assetBaseName + (nativeTk ? ".png" : ".jpg") }

    private var retryFile: URL? {
        if let regeneratedFile { return regeneratedFile }
        guard retriesFile, let file = reference?.savedFileLocation else { return nil }
        guard let retryExtension, retryExtension != file.pathExtension.lowercased() else { return file }
        return file.deletingPathExtension().appendingPathExtension(retryExtension)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(codeFile != nil ? "Guardar «\(filename)»" : (retriesFile ? "Recuperar archivo" : mode.title))
                .font(.title3.bold())
            if mode == .edit {
                HStack {
                    if let file = retryFile ?? original?.url ?? reference?.savedFileLocation {
                        Label(file.lastPathComponent, systemImage: "doc.text")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if original == nil, retryAccess == nil, reference != nil {
                        Button("Autorizar carpeta…", action: authorizeReference)
                            .disabled(operation != nil)
                    } else if original == nil {
                        Button("Elegir archivo…") { selecting = true }
                    }
                }
            }

            if !autoGenerate {
                TextField(mode == .create ? "Describe el programa…" : "Describe los cambios…",
                          text: $instruction, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...5)
                    .disabled(operation != nil)
            }
            if conversion, proposed != nil {
                Text("Conversión preparada como «\(filename)».")
                    .foregroundStyle(.secondary)
            } else if mode == .create, let folder = destination?.folder {
                Text("Torii guardará «\(filename)» en la carpeta «\(folder)» dentro de la ubicación que elijas.")
                    .foregroundStyle(.secondary)
            } else if mode == .edit, proposed != nil {
                Text("Cambios preparados para «\(original?.url.lastPathComponent ?? "")».")
                    .foregroundStyle(.secondary)
            }
            if nativeTk, codeFile == nil, proposed != nil {
                Text("Para abrir este programa, instala Tkinter en tu Python 3.12.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            HStack {
                if operation != nil {
                    ProgressView().controlSize(.small)
                    Text(mode == .create ? "Generando archivo…" : "Preparando cambios…")
                        .foregroundStyle(.secondary)
                }
                Button(operation == nil ? "Cerrar" : "Detener", role: .cancel) {
                    operation?.cancel()
                    onClose()
                }
                Spacer()
                if proposed == nil && (!autoGenerate || error != nil || mode == .edit) && operation == nil {
                    Button(mode == .create ? "Generar" : "Preparar cambios", action: generate)
                        .disabled(operation != nil || instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || (mode == .edit && original == nil && retryAccess == nil))
                }
                if let proposed {
                    if mode == .create || conversion {
                        Button("Elegir ubicación…") { chooseDestination() }
                            .buttonStyle(.borderedProminent)
                    } else if let original {
                        Button("Guardar copia…") { exporting = true }
                            .disabled(operation != nil || proposed.isEmpty)
                        Button("Aplicar al original…") { confirming = true }
                            .buttonStyle(.borderedProminent)
                            .disabled(operation != nil || proposed.isEmpty || proposed == original.text)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
        .fileImporter(isPresented: $selecting, allowedContentTypes: [.item]) { result in
            do {
                original = try SourceSnapshot(url: result.get())
                proposed = nil
                error = nil
                if autoGenerate { generate() }
            } catch { self.error = error.localizedDescription }
        }
        .fileExporter(
            isPresented: $exporting,
            document: SourceExport(text: proposed ?? ""),
            contentType: .data,
            defaultFilename: SourceSnapshot.safeFilename(original?.url.lastPathComponent ?? filename)
        ) { result in
            switch result {
            case .success(let url):
                onSave(url, try? SourceFolderPreference.bookmark(for: url))
            case .failure(let error):
                self.error = error.localizedDescription
            }
        }
        .alert("¿Aplicar los cambios al original?", isPresented: $confirming, presenting: original) { source in
            Button("Aplicar cambios") {
                guard let proposed else { return }
                do {
                    try source.apply(proposed)
                    onSave(source.url, try? SourceFolderPreference.bookmark(for: source.access))
                } catch { self.error = error.localizedDescription }
            }
            Button("Cancelar", role: .cancel) {}
        } message: { source in
            Text("Se actualizará «\(source.url.lastPathComponent)».")
        }
        .task {
            if let codeFile {
                guard proposed == nil else { return }
                let target = SourceDestination(prompt: instruction)
                filename = target.filename ?? codeFile.filename
                destination = target
                proposed = codeFile.contents
                saveGeneratedFile()
            } else if mode == .edit, let reference {
                loadReference(reference)
            } else if autoGenerate && proposed == nil && mode == .create {
                generate()
            }
        }
        .onDisappear { operation?.cancel() }
        .onChange(of: error) { _, message in
            if message != nil { onError() }
        }
    }

    private func loadReference(_ reference: ChatTurn, access: URL? = nil) {
        guard let file = reference.savedFileLocation else { return }
        do {
            let savedAccess = reference.savedFileBookmark.flatMap { try? SourceFolderPreference.folder(from: $0) }
            let configured = try? SourceFolderPreference.folder(from: outputBookmark)
            let root = access ?? savedAccess ?? configured.flatMap { directory in
                file.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/") ? directory : nil
            } ?? file.deletingLastPathComponent()
            if let retryFile {
                let accessed = root.startAccessingSecurityScopedResource()
                defer { if accessed { root.stopAccessingSecurityScopedResource() } }
                do {
                    let values = try retryFile.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard values.isRegularFile == true, values.isSymbolicLink != true else {
                        error = "La ubicación de «\(retryFile.lastPathComponent)» está ocupada por otro tipo de archivo."
                        return
                    }
                    if SourceTask.recreatesFile(instruction) {
                        let name = retryFile.deletingPathExtension().lastPathComponent
                        let parent = retryFile.deletingLastPathComponent()
                        regeneratedFile = parent.appending(path: "\(name)-\(UUID().uuidString.prefix(6).lowercased())")
                            .appendingPathExtension(retryFile.pathExtension)
                        retryAccess = root
                    } else {
                        onSave(retryFile, try? SourceFolderPreference.bookmark(for: root))
                        return
                    }
                } catch let failure as CocoaError where failure.code == .fileReadNoSuchFile || failure.code == .fileNoSuchFile {
                    retryAccess = root
                }
            }
            do {
                original = try SourceSnapshot(url: file, access: root)
            } catch let failure as CocoaError where retryAccess != nil &&
                (failure.code == .fileReadNoSuchFile || failure.code == .fileNoSuchFile) {
                original = nil
            }
            error = nil
            if let access, let bookmark = try? SourceFolderPreference.bookmark(for: access) {
                onAuthorize(reference.id, bookmark)
            }
            if autoGenerate { generate() }
        } catch {
            retryAccess = nil
            self.error = "Autoriza la carpeta de «\(file.lastPathComponent)» para recuperar el archivo de este chat."
        }
    }

    private func authorizeReference() {
        guard let reference, let file = reference.savedFileLocation else { return }
        let parent = file.deletingLastPathComponent()
        SourceFolderPicker.present(title: "Autorizar carpeta", message: "Autoriza la carpeta de «\(file.lastPathComponent)».",
                                   initialFolder: parent) { chosen in
            guard chosen.standardizedFileURL.path == parent.standardizedFileURL.path else {
                error = "Elige la carpeta que contiene «\(file.lastPathComponent)»."
                return
            }
            loadReference(reference, access: chosen)
        }
    }

    private func generate() {
        guard operation == nil else { return }
        let source = original
        let target = SourceDestination(prompt: instruction)
        let conversionName = retryFile?.lastPathComponent ?? source.flatMap { source in
            SourceTask.requestedExtension(in: target.instruction).flatMap { ext in
                ext == source.url.pathExtension.lowercased() ? nil :
                    source.url.deletingPathExtension().lastPathComponent + "." + ext
            }
        }
        guard [target.folder, target.filename].compactMap({ $0 }).allSatisfy(SourceDestination.isValidComponent) else {
            error = "Usa un nombre de carpeta y archivo sin rutas ni caracteres de control."
            return
        }
        error = nil
        operation = Task {
            defer { operation = nil }
            do {
                let attachedAsset = image != nil && (mode == .create || conversionName != nil)
                let result = try await SourceWriter.propose(
                    instruction: target.instruction,
                    original: origin != nil && SourceTask.recreatesFile(instruction) ? nil : source,
                    originalRequest: conversionName == nil ? nil :
                        (origin?.prompt ?? reference?.prompt).map { SourceDestination(prompt: $0).instruction },
                    image: image,
                    assetName: attachedAsset ? assetName : nil, conversionName: conversionName,
                    requestedFilename: target.filename
                )
                try Task.checkCancellation()
                filename = conversionName ?? target.filename ?? SourceSnapshot.safeFilename(result.filename)
                proposed = result.contents
                destination = retriesFile ? SourceDestination(prompt: "") : target
                conversion = conversionName != nil
                if let retryFile, let retryAccess {
                    save(in: retryFile.deletingLastPathComponent(), access: retryAccess)
                } else if mode == .create {
                    saveGeneratedFile()
                } else if conversion, let source {
                    saveConversion(beside: source)
                }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
    private func saveGeneratedFile() {
        do {
            if let folder = try SourceFolderPreference.folder(from: outputBookmark) {
                save(in: folder)
            }
        } catch { self.error = error.localizedDescription }
    }

    private func saveConversion(beside source: SourceSnapshot) {
        let parent = source.url.deletingLastPathComponent()
        save(in: parent, access: source.access)
    }

    private func chooseDestination() {
        error = nil
        let message = destination?.folder.map { "Torii creará «\($0)» dentro de la ubicación que elijas." }
            ?? "Torii guardará «\(filename)» en la carpeta que elijas."
        SourceFolderPicker.present(title: "Ubicación del programa", message: message,
                                   initialFolder: retryFile?.deletingLastPathComponent()
                                       ?? (conversion ? original?.url.deletingLastPathComponent() : nil)) { folder in
            save(in: folder)
        }
    }

    private func save(in folder: URL, access: URL? = nil) {
        guard let destination, let proposed else { return }
        let root = access ?? folder
        let accessed = root.startAccessingSecurityScopedResource()
        defer { if accessed { root.stopAccessingSecurityScopedResource() } }
        do {
            let asset = codeFile == nil ? try image.map { (name: assetName, data: nativeTk ? try $0.png() : $0.jpeg) } : nil
            let file = try destination.save(proposed, named: filename, inside: folder, asset: asset)
            let bookmark = (try? SourceFolderPreference.bookmark(for: root))
                ?? (try? SourceFolderPreference.bookmark(for: file))
            onSave(file, bookmark)
        } catch { self.error = error.localizedDescription }
    }

}

private struct SourceExport: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
        self.text = text
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
