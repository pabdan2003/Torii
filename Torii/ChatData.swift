import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ChatModel: String, Codable, Sendable {
    // Retained for decoding the author of historical cloud responses.
    case system, pcc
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
    var answeredBy: ChatModel?
    var contextUsage: ContextUsage?
    var isDesktopAction: Bool?
    var savedFileURL: URL?
    var savedFileBookmark: Data?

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
