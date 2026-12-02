import Foundation
import Darwin

struct FileCreation {
    enum Color: Int, CaseIterable {
        case gray = 1, green, purple, blue, yellow, red, orange

        var name: String {
            switch self {
            case .gray: "gris"
            case .green: "verde"
            case .purple: "morado"
            case .blue: "azul"
            case .yellow: "amarillo"
            case .red: "rojo"
            case .orange: "naranja"
            }
        }

        init?(_ text: String) {
            switch text.lowercased() {
            case "gris", "gray", "grey": self = .gray
            case "verde", "green": self = .green
            case "morado", "morada", "violeta", "purpura", "púrpura", "purple": self = .purple
            case "azul", "blue": self = .blue
            case "amarillo", "amarilla", "yellow": self = .yellow
            case "rojo", "roja", "red": self = .red
            case "naranja", "anaranjado", "anaranjada", "orange": self = .orange
            default: return nil
            }
        }
    }

    let name: String
    let folder: Bool
    let color: Color?
    let content: String
    let directory: FileManager.SearchPathDirectory?

    static func isRequest(_ prompt: String) -> Bool {
        do { return try parse(prompt) != nil }
        catch { return true }
    }

    static func parse(_ prompt: String) throws -> Self? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let order = trimmed.wholeMatch(of: #/(?is)(?:(?:por favor[, ]*|quiero que |puedes ))?(?:crea|créame|creame|haz|hazme|genera|crear|añade) +(?:un |una |el |la )?(carpeta|directorio|archivo)(?: +(.*))?/#)
        else { return nil }
        let folder = order.1.lowercased() != "archivo"
        var remainder = String(order.2 ?? "")
        var content = ""
        if !folder, let literal = remainder.firstMatch(of: #/(?is)(?:,?\s+)?(?:con (?:el )?(?:texto|contenido)|que diga)\s*[: ]\s*(.+)$/#) {
            content = unquote(String(literal.1))
            remainder.removeSubrange(literal.range)
        }
        var directory: FileManager.SearchPathDirectory?
        if let place = remainder.firstMatch(of: #/(?i)\ben\s+(?:(?:el|la|mis)\s+)?(escritorio|desktop|descargas|downloads|documentos|documents)\b/#) {
            switch place.1.lowercased() {
            case "escritorio", "desktop": directory = .desktopDirectory
            case "descargas", "downloads": directory = .downloadsDirectory
            default: directory = .documentDirectory
            }
            remainder.removeSubrange(place.range)
        }
        var color: Color?
        if folder, let specified = remainder.firstMatch(of: #/(?i)\b(?:de\s+)?color\s+([\p{L}]+)\b/#) {
            guard let requested = Color(String(specified.1)) else {
                throw ChatError("Finder admite rojo, naranja, amarillo, verde, azul, morado y gris.")
            }
            color = requested
            remainder.removeSubrange(specified.range)
        } else if folder, let prefix = remainder.firstMatch(of: #/(?i)^\s*([\p{L}]+)\s+(?=(?:que se llame|llamad[ao]|con (?:el )?nombre|de nombre)\b)/#),
                  let requested = Color(String(prefix.1)) {
            color = requested
            remainder.removeSubrange(prefix.range)
        }
        remainder = remainder.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.!?")))
        if let prefix = remainder.firstMatch(of: #/(?i)^(?:que se llame|llamad[ao]|con (?:el )?nombre|de nombre|vac[ií]o\s+llamado)\s+/#) {
            remainder.removeSubrange(prefix.range)
        } else if !folder, unquote(remainder) == remainder,
                  remainder.wholeMatch(of: #/[\p{L}\p{N}_-]+(?:\.[\p{L}\p{N}_-]+)+/#) == nil {
            return nil
        }
        let name = unquote(remainder.trimmingCharacters(in: .whitespacesAndNewlines))
        guard SourceDestination.isValidComponent(name) else {
            throw ChatError("Indica un nombre de \(folder ? "carpeta" : "archivo") válido, sin barras ni rutas.")
        }
        if !folder, ["pdf", "docx", "xlsx", "pptx", "png", "jpg", "jpeg", "zip", "app"].contains((name as NSString).pathExtension.lowercased()) {
            throw ChatError("Para crear un archivo vacío o con texto, usa una extensión de texto como .txt, .md o .csv.")
        }
        return Self(name: name, folder: folder, color: color, content: content, directory: directory)
    }

    private static func unquote(_ text: String) -> String {
        guard let first = text.first, let last = text.last, text.count >= 2,
              (first == last && ["\"", "'"].contains(first)) || (first == "«" && last == "»") || (first == "“" && last == "”")
        else { return text }
        return String(text.dropFirst().dropLast())
    }

    func create(in parent: URL, tagNames: [String]) throws -> (url: URL, colorApplied: Bool) {
        let accessed = parent.startAccessingSecurityScopedResource()
        defer { if accessed { parent.stopAccessingSecurityScopedResource() } }
        let target = parent.appending(path: name, directoryHint: folder ? .isDirectory : .notDirectory)
        if folder {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            if let color {
                do {
                    var url = target
                    var values = URLResourceValues()
                    values.labelNumber = color.rawValue
                    try url.setResourceValues(values)
                    let localized = Locale.preferredLanguages.first?.lowercased().hasPrefix("es") == true
                    let tagName = !localized && tagNames.indices.contains(color.rawValue) && !tagNames[color.rawValue].isEmpty
                        ? tagNames[color.rawValue] : color.name.capitalized
                    // Finder stores each tag's color alongside its name for folder tinting.
                    let tags = try PropertyListSerialization.data(fromPropertyList: ["\(tagName)\n\(color.rawValue)"], format: .binary, options: 0)
                    let status = tags.withUnsafeBytes { bytes in
                        setxattr(url.path, "com.apple.metadata:_kMDItemUserTags", bytes.baseAddress,
                                 bytes.count, 0, XATTR_NOFOLLOW)
                    }
                    guard status == 0 else { return (target, false) }
                } catch {
                    return (target, false)
                }
            }
            return (target, true)
        }
        return (try SourceDestination(prompt: "").save(content, named: name, inside: parent), true)
    }
}
