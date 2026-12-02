import AppKit

@MainActor
enum SourceFolderPicker {
    static func present(title: String, message: String, initialFolder: URL? = nil, completion: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.title = title
        panel.message = message
        panel.prompt = "Elegir carpeta"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let home = FileManager.default.homeDirectory(forUser: NSUserName())
            ?? FileManager.default.homeDirectoryForCurrentUser
        panel.directoryURL = initialFolder ?? home.appending(path: "Documents", directoryHint: .isDirectory)
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let folder = panel.url { completion(folder) }
        }
        if let window = NSApp.keyWindow, window.attachedSheet == nil {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }
}
