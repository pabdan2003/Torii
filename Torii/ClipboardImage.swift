import AppKit
import UniformTypeIdentifiers

@MainActor
enum ClipboardImage {
    static func read(from pasteboard: NSPasteboard) -> Result<ChatImage, any Error>? {
        if pasteboard.types?.contains(.fileURL) == true {
            let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
            if let files = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
               let first = files.first(where: {
                   UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true
               }) {
                return Result { try ChatImage(url: first) }
            }
            // Finder may also include a raster icon for a copied file.
            return nil
        }

        let candidates = (pasteboard.types ?? []).filter {
            UTType($0.rawValue)?.conforms(to: .image) == true
        }
        for type in candidates {
            if let data = pasteboard.data(forType: type),
               let image = try? ChatImage(data: data, name: "Imagen pegada") {
                return .success(image)
            }
        }
        if !candidates.isEmpty {
            return .failure(ChatError("Vuelve a copiarla o usa Adjuntar imagen."))
        }
        return nil
    }
}
