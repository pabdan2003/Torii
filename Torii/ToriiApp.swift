import SwiftUI

@main
struct ToriiApp: App {
    @State private var chat = ChatState()
    @State private var showsAppearance = false
    @AppStorage("toriiShowsKitsune") private var showsKitsune = true

    var body: some Scene {
        Window("Torii", id: "chat") {
            ChatView(chat: chat, showsAppearance: $showsAppearance, showsKitsune: $showsKitsune)
                .frame(minWidth: 690, minHeight: 510)
        }
        .defaultSize(width: 1000, height: 710)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nuevo chat") { chat.newChat() }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(chat.archiveError != nil)
            }
            CommandGroup(after: .appInfo) {
                Toggle("Mascota flotante", isOn: $showsKitsune)
                Button("Apariencia…") { showsAppearance.toggle() }
                    .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
