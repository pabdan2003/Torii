import Foundation
import ImageIO
import UniformTypeIdentifiers

struct LocalModel: Codable, Hashable, Sendable {
    let endpoint: URL?
    let name: String
    var importID: UUID? = nil

    static let mlxRoot = URL.applicationSupportDirectory.appending(path: "Torii/MLX", directoryHint: .isDirectory)

    static func importDirectory(_ id: UUID, in root: URL = mlxRoot) -> URL {
        root.appending(path: "Imports/\(id.uuidString)", directoryHint: .isDirectory)
    }

    static func importFolder(_ source: URL, into root: URL = mlxRoot) throws -> LocalModel {
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        let files = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        let contents = try files.contentsOfDirectory(at: source, includingPropertiesForKeys: Array(keys),
                                                      options: .skipsHiddenFiles)
        let candidates = try contents.filter { url in
            guard ["json", "safetensors", "jinja", "model", "txt", "tiktoken"].contains(url.pathExtension.lowercased()) else {
                return false
            }
            let info = try url.resourceValues(forKeys: keys)
            guard info.isSymbolicLink != true else {
                throw ChatError("Elige una carpeta exportada de MLX con archivos completos. Esta contiene enlaces simbólicos.")
            }
            return info.isRegularFile == true
        }
        let names = Set(candidates.map(\.lastPathComponent))
        guard names.contains("config.json"), candidates.contains(where: { $0.pathExtension == "safetensors" }) else {
            throw ChatError("Elige la carpeta MLX que contiene config.json y los pesos .safetensors.")
        }
        struct Config: Decodable { let model_type: String }
        let config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: source.appending(path: "config.json")))
        guard !config.model_type.isEmpty else { throw ChatError("El archivo config.json no indica el tipo de modelo.") }
        if names.contains("model.safetensors.index.json") {
            struct Index: Decodable { let weight_map: [String: String] }
            let indexURL = source.appending(path: "model.safetensors.index.json")
            let index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: indexURL))
            let shards = Set(index.weight_map.values)
            guard !shards.isEmpty, shards.isSubset(of: names),
                  shards.allSatisfy({ $0.hasSuffix(".safetensors") }) else {
                throw ChatError("Faltan fragmentos de los pesos que enumera el índice del modelo.")
            }
        }
        let id = UUID()
        let folder = importDirectory(id, in: root)
        let weights = folder.appending(path: "weights", directoryHint: .isDirectory)
        do {
            try files.createDirectory(at: weights, withIntermediateDirectories: true)
            for file in candidates {
                try files.copyItem(at: file, to: weights.appending(path: file.lastPathComponent))
            }
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
        return LocalModel(endpoint: nil, name: source.lastPathComponent, importID: id)
    }

    static func endpoint(from value: String) -> URL? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var url = URLComponents(string: text.contains("://") ? text : "http://" + text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              ["localhost", "127.0.0.1", "::1", "[::1]"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard path.isEmpty || path == "v1" else { return nil }
        url.path = "/v1"
        return url.url
    }
}

enum ChatModel: Codable, Hashable, Sendable {
    case system, qwen
    case pcc // Retenido para leer respuestas históricas.
    case local(LocalModel)

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let name = try? container.decode(String.self) {
            switch name {
            case "system": self = .system
            case "qwen": self = .qwen
            case "pcc": self = .pcc
            default: throw DecodingError.dataCorruptedError(in: container, debugDescription: "Modelo desconocido")
            }
        } else {
            self = .local(try container.decode(LocalModel.self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .system: try container.encode("system")
        case .qwen: try container.encode("qwen")
        case .pcc: try container.encode("pcc")
        case .local(let profile): try container.encode(profile)
        }
    }

    var usesAgentTools: Bool {
        switch self {
        case .qwen, .local: true
        case .system, .pcc: false
        }
    }

    var usesBundledMLX: Bool {
        switch self {
        case .qwen: true
        case .local(let profile): profile.importID != nil
        default: false
        }
    }

    var displayName: String {
        switch self {
        case .system: "Modelo local"
        case .qwen: "Qwen3.5‑9B (MLX)"
        case .pcc: "Modelo anterior"
        case .local(let model): model.name
        }
    }
}

struct ChatImage: Codable, Equatable, Sendable {
    let name: String
    let jpeg: Data

    init(url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        try self.init(source: CGImageSourceCreateWithURL(url as CFURL, nil), name: url.lastPathComponent)
    }

    init(data: Data, name: String) throws {
        try self.init(source: CGImageSourceCreateWithData(data as CFData, nil), name: name)
    }

    private init(source: CGImageSource?, name: String) throws {
        guard let source, let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024
        ] as CFDictionary) else {
            throw ChatError("No se pudo abrir la imagen. Prueba con PNG, JPEG o HEIC.")
        }
        try self.init(image: thumbnail, name: name)
    }

    init(image: CGImage, name: String) throws {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ) else {
            throw ChatError("No se pudo preparar la imagen.")
        }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: 0.86
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ChatError("No se pudo preparar la imagen.")
        }
        self.name = name
        jpeg = data as Data
    }

    func decoded() throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ChatError("No se pudo leer la imagen guardada.")
        }
        return image
    }

    func png() throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw ChatError("No se pudo preparar la imagen PNG.")
        }
        CGImageDestinationAddImage(destination, try decoded(), nil)
        guard CGImageDestinationFinalize(destination) else { throw ChatError("No se pudo preparar la imagen PNG.") }
        return data as Data
    }
}

struct ContextUsage: Codable, Equatable, Sendable {
    let tokens: Int
    let limit: Int

    var fraction: Double { Double(tokens) / Double(max(1, limit)) }
}

struct ChatProject: Codable, Identifiable {
    var id = UUID()
    let name: String
}

struct ChatTurn: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    let prompt: String
    let image: ChatImage?
    var answer: String?
    var resultImage: ChatImage?
    var answeredBy: ChatModel?
    var contextUsage: ContextUsage?
    var reachedOutputLimit: Bool?
    var isDesktopAction: Bool?
    var savedFileURL: URL?
    var savedFileBookmark: Data?
    var document: ChatDocument?
    var webSources: [ChatWebSource]?
    var researchQuery: String?
    var moonContext: String?
    var moonReceipt: String?
    var memoryNote: String?
    var localRecall: [String]?

    var savedFileLocation: URL? {
        guard isDesktopAction == true else { return nil }
        if let savedFileURL, savedFileURL.isFileURL { return savedFileURL }
        return reportedFileLocation
    }

    var reportedFileLocation: URL? {
        guard let answer else { return nil }
        let prefix = "Guardé «"
        guard answer.hasPrefix(prefix), answer.hasSuffix("."),
              let separator = answer.range(of: "» en ") else { return nil }
        let name = String(answer.dropFirst(prefix.count)[..<separator.lowerBound])
        let folder = String(answer[separator.upperBound...].dropLast())
        guard SourceDestination.isValidComponent(name), folder.hasPrefix("/"),
              !folder.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return URL(filePath: folder, directoryHint: .isDirectory)
            .appending(path: name, directoryHint: .notDirectory)
    }
}

struct Conversation: Codable, Equatable, Identifiable {
    var id = UUID()
    var updated = Date()
    var model: ChatModel = .system
    var projectID: UUID?
    var turns: [ChatTurn] = []

    func recall(from conversations: [Conversation], about prompt: String) -> [String] {
        func words(_ text: String) -> Set<String> {
            let normalized = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            return Set(normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).filter { $0.count > 2 }.map(String.init))
        }
        let query = words(prompt)
        let records = conversations.filter { $0.id == id || (projectID != nil && $0.projectID == projectID) }
            .flatMap { chat in
                chat.turns.reversed().compactMap { item -> String? in
                    if let note = item.memoryNote { return "Nota guardada a petición del usuario: \(note)" }
                    if let receipt = item.moonReceipt { return String("Operación anterior de Moon: \(item.prompt) → \(receipt)".prefix(750)) }
                    return nil
                }
            }
        let ranked: [(item: String, order: Int, matches: Int)] = records.enumerated().map { index, record in
            (record, index, words(record).intersection(query).count)
        }
        let sorted = ranked.sorted { left, right in
            left.matches == right.matches ? left.order < right.order : left.matches > right.matches
        }
        return sorted.prefix(3).map { $0.item }
    }

    var savedResults: [ChatTurn] {
        var seen: Set<URL> = []
        return turns.reversed().filter {
            guard let file = $0.savedFileLocation else { return false }
            return seen.insert(file).inserted
        }
    }

    func sourceResult(for instruction: String) -> ChatTurn? {
        let files = savedResults.filter { $0.savedFileLocation?.hasDirectoryPath == false }
        if let named = files.first(where: {
            guard let file = $0.savedFileLocation else { return false }
            return instruction.range(of: file.lastPathComponent, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }) { return named }
        let folded = instruction.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if folded.contains("acabas de") || folded.contains("archivo anterior") ||
            folded.contains("ultimo archivo") || folded.contains("ese archivo") ||
            folded.contains("este archivo") || folded.contains("conviertelo") || folded.contains("hazlo en") {
            return files.first
        }
        return nil
    }

    func sourceRetry(for instruction: String) -> (reference: ChatTurn, fileExtension: String?)? {
        guard SourceTask.isFileRetry(instruction),
              let reference = sourceResult(for: instruction) ?? savedResults.first(where: { $0.savedFileLocation?.hasDirectoryPath == false })
        else { return nil }
        guard let index = turns.firstIndex(where: { $0.id == reference.id }) else { return nil }
        let previous = turns.suffix(from: turns.index(after: index))
        let request = instruction.components(separatedBy: ", solo ").first ?? instruction
        return (reference, SourceTask.requestedExtension(in: request)
                ?? previous.reversed().lazy.filter { SourceTask.isFileRetry($0.prompt) }
                    .compactMap { SourceTask.requestedExtension(in: $0.prompt) }.first)
    }

    func sourceOrigin(for reference: ChatTurn) -> ChatTurn? {
        guard let file = reference.savedFileLocation,
              let index = turns.firstIndex(where: { $0.id == reference.id }) else { return nil }
        let stem = file.deletingPathExtension().standardizedFileURL.path
        return turns[...index].reversed().first {
            $0.savedFileLocation?.deletingPathExtension().standardizedFileURL.path == stem
                && SourceTask(prompt: $0.prompt) == .create
        }
    }

    var recentCodeFile: ChatCodeFile? {
        for turn in turns.reversed() {
            guard let answer = turn.answer else { continue }
            if ChatCodeFile.isSaveRequest(turn.prompt),
               (turn.reportedFileLocation != nil && turn.isDesktopAction != true || answer == "Tarea cancelada.") {
                continue
            }
            return turn.isDesktopAction == true ? nil : ChatCodeFile(answer: answer)
        }
        return nil
    }

    var title: String {
        guard let first = turns.first else { return "Nuevo chat" }
        let words = first.prompt.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.isEmpty ? first.image?.name ?? "Nuevo chat" : String(words.prefix(64))
    }
}

struct ChatError: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

struct ChatArchive {
    let directory: URL

    static var local: Self {
        let support = URL.applicationSupportDirectory
        return Self(directory: support.appending(path: "Bruma/Conversaciones", directoryHint: .isDirectory))
    }

    private var projectFile: URL { directory.appending(path: "Proyectos.plist") }

    func loadProjects() throws -> [ChatProject] {
        guard FileManager.default.fileExists(atPath: projectFile.path) else { return [] }
        return try PropertyListDecoder().decode([ChatProject].self, from: Data(contentsOf: projectFile))
    }

    func saveProjects(_ projects: [ChatProject]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try PropertyListEncoder().encode(projects).write(to: projectFile, options: .atomic)
    }

    func load() throws -> [Conversation] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { try JSONDecoder().decode(Conversation.self, from: Data(contentsOf: $0)) }
            .sorted { $0.updated > $1.updated }
    }

    func save(_ conversation: Conversation) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(conversation).write(to: location(conversation.id), options: .atomic)
    }

    func delete(_ id: UUID) throws {
        let file = location(id)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    private func location(_ id: UUID) -> URL {
        directory.appending(path: id.uuidString).appendingPathExtension("json")
    }
}
