import Foundation
import AppKit

enum MoonBridge {
    private static let bundleID = "com.github.pabdan2003.moon"

    @MainActor
    static func applicationURL() -> URL? {
        let nearby = Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "Moon.app")
        let installed = URL(filePath: "/Applications/Moon.app")
        return [nearby, installed].first { Bundle(url: $0)?.bundleIdentifier == bundleID }
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    @MainActor
    static func openApplication() async throws {
        guard let url = applicationURL() else { throw ChatError("No encontré Moon. Instala la versión incluida con Torii.") }
        do {
            try await DesktopApp(name: "Moon", url: url).open()
        } catch {
            throw ChatError("macOS no pudo abrir Moon. \(error.localizedDescription)")
        }
    }

    @MainActor
    static func perform(_ action: MLXChatModel.Plan.Action, edits: [MLXChatModel.Plan.Edit]? = nil,
                        revision: String? = nil) async throws -> String {
        guard [.inspect, .clearCanvas, .deleteSelection, .createLED, .replaceWithLED, .edit, .simulateDC, .createRCOscillator, .create555Astable].contains(action) else {
            throw ChatError("Acción de Moon no disponible.")
        }
        let endpoint = try await connection()
        let url = URL(string: "http://127.0.0.1:\(endpoint.port)/v1/action")!
        var request = URLRequest(url: url, timeoutInterval: 105)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + endpoint.token, forHTTPHeaderField: "Authorization")
        struct Payload: Encodable {
            let action: String
            let edits: [MLXChatModel.Plan.Edit]?
            let revision: String?
        }
        request.httpBody = try JSONEncoder().encode(Payload(action: action.rawValue, edits: edits, revision: revision))
        let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            try Task.checkCancellation()
            throw ChatError("Moon no respondió. Usa la versión de Moon incluida con Torii.")
        }
        let result = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let error = result?["error"] as? String { throw ChatError(error) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let result else {
            throw ChatError("Moon no devolvió un resultado válido.")
        }
        if action != .edit, let message = result["message"] as? String { return message }
        return String(decoding: data, as: UTF8.self)
    }

    static func report(_ payload: String) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any]) ?? [:]
    }

    @MainActor
    private static func connection() async throws -> (port: UInt16, token: String) {
        #if TORII_SMOKE
        let environment = ProcessInfo.processInfo.environment
        if let value = environment["TORII_TEST_MOON_PORT"], let port = UInt16(value),
           let file = environment["TORII_TEST_MOON_CONNECTION"], let token = readToken(at: file) {
            return (port, token)
        }
        #endif
        return (18766, try await connectionToken())
    }

    @MainActor
    private static func connectionToken() async throws -> String {
        if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
            try await openApplication()
        }
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { throw ChatError("No se encontró la carpeta del usuario.") }
        let path = URL(filePath: String(cString: home)).appending(path: "Library/Application Support/Torii/Moon/connection").path
        for _ in 0..<30 {
            if let token = readToken(at: path) { return token }
            try await Task.sleep(for: .milliseconds(350))
        }
        throw ChatError("Moon está abierto, pero la conexión automática no respondió. Comprueba que sea el Moon incluido con Torii.")
    }

    static func readToken(at path: String) -> String? {
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == getuid(), info.st_mode & 0o077 == 0, info.st_size == 43 else { return nil }
        var bytes = [UInt8](repeating: 0, count: 43)
        guard read(file, &bytes, bytes.count) == bytes.count else { return nil }
        let token = String(decoding: bytes, as: UTF8.self)
        return token.wholeMatch(of: #/[A-Za-z0-9_-]{43}/#) != nil ? token : nil
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
