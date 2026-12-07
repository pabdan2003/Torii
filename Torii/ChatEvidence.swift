import Foundation
import PDFKit

struct ChatDocument: Codable, Equatable, Sendable {
    let name: String
    let excerpt: String
    let truncated: Bool

    static let characterLimit = 5000

    static func read(_ url: URL) throws -> Self {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let properties = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard properties.isRegularFile == true, let size = properties.fileSize else {
            throw ChatError("Selecciona un archivo de texto o PDF.")
        }
        let source: String
        var partial = false
        if url.pathExtension.lowercased() == "pdf" {
            guard size <= 25_000_000 else { throw ChatError("El PDF supera el límite de 25 MB.") }
            guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
                throw ChatError("El PDF está bloqueado o no se pudo abrir.")
            }
            var pages: [String] = []
            var count = 0
            let pageLimit = min(pdf.pageCount, 30)
            for index in 0..<pageLimit {
                let text = pdf.page(at: index)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !text.isEmpty {
                    let page = "Página \(index + 1)\n" + text
                    pages.append(page)
                    count += page.count
                }
                if count >= characterLimit {
                    partial = index + 1 < pdf.pageCount
                    break
                }
            }
            source = pages.joined(separator: "\n\n")
            partial = partial || pageLimit < pdf.pageCount
        } else {
            guard size <= 1_000_000 else { throw ChatError("El archivo de texto supera el límite de 1 MB.") }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let data = try file.read(upToCount: 1_000_001) ?? Data()
            guard data.count <= 1_000_000,
                  let text = String(data: data, encoding: .utf8),
                  !text.unicodeScalars.contains(where: { $0.value < 32 && ![9, 10, 13].contains($0.value) }) else {
                throw ChatError("El archivo debe ser texto UTF-8 o un PDF con texto seleccionable.")
            }
            source = text
        }
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw ChatError("No encontré texto. Si es un PDF escaneado, puedes adjuntar una imagen de la página.")
        }
        return Self(name: url.lastPathComponent, excerpt: String(text.prefix(characterLimit)),
                    truncated: partial || text.count > characterLimit)
    }
}

struct ChatWebSource: Codable, Equatable, Sendable {
    let title: String
    let url: URL
    let excerpt: String
}
