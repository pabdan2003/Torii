import SwiftUI
@preconcurrency import ScreenCaptureKit

struct WindowCapture: View {
    private enum Target: Hashable {
        case window(CGWindowID)
        case screen(CGDirectDisplayID)
    }

    var onCapture: (ChatImage) -> Void
    var onImport: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var windows: [SCWindow] = []
    @State private var displays: [SCDisplay] = []
    @State private var ownApps: [SCRunningApplication] = []
    @State private var selected: Target?
    @State private var showingScreens: Bool
    @State private var busy = true
    @State private var visible = true
    @State private var error: String?

    init(preferScreen: Bool, onCapture: @escaping (ChatImage) -> Void, onImport: @escaping () -> Void) {
        _showingScreens = State(initialValue: preferScreen)
        self.onCapture = onCapture
        self.onImport = onImport
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Capturar pantalla o ventana").font(.title3.bold())
            Text("Elige qué quieres capturar. La vista previa aparecerá en el borrador.")
                .foregroundStyle(.secondary)
            if let error {
                Text(error).font(.callout)
                Text("Para guardar una captura manualmente, pulsa ⇧⌘4 y selecciona un área. Pulsa Espacio si prefieres capturar una ventana.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if !busy || !displays.isEmpty {
                Picker("Qué capturar", selection: $showingScreens) {
                    Text("Ventanas").tag(false)
                    Text("Pantallas").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: showingScreens) { selected = nil }

                List(selection: $selected) {
                    if showingScreens {
                        ForEach(Array(displays.enumerated()), id: \.element.displayID) { index, display in
                            Label("Pantalla \(index + 1) · \(display.width) × \(display.height)", systemImage: "display")
                                .tag(Target.screen(display.displayID))
                        }
                    } else {
                        ForEach(windows, id: \.windowID) { window in
                            let appName = window.owningApplication?.applicationName ?? "Ventana"
                            let title = window.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title.isEmpty ? appName : title).lineLimit(1)
                                if !title.isEmpty { Text(appName).font(.caption).foregroundStyle(.secondary) }
                            }
                            .tag(Target.window(window.windowID))
                        }
                    }
                }
                .frame(height: 220)
                if !showingScreens, windows.isEmpty {
                    Text("Abre una ventana de otra app y reintenta, o elige Pantallas.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                if busy { ProgressView().controlSize(.small).accessibilityLabel("Preparando captura") }
                Button("Adjuntar archivo…", action: onImport)
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                if error != nil || (windows.isEmpty && !showingScreens) {
                    Button("Reintentar") { Task { await loadTargets() } }
                        .disabled(busy)
                }
                Button("Capturar") { Task { await capture() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || selected == nil)
            }
        }
        .padding(24)
        .frame(width: 490)
        .task { await loadTargets() }
        .onDisappear { visible = false }
    }

    private func loadTargets() async {
        guard visible else { return }
        busy = true
        defer { busy = false }
        error = nil
        selected = nil
        windows = []
        displays = []
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            error = "Activa Torii en Ajustes del Sistema → Privacidad y seguridad → Grabación de pantalla y audio del sistema. Si macOS te lo pide, vuelve a abrir Torii."
            return
        }
        do {
            let available = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard visible, !Task.isCancelled else { return }
            ownApps = available.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
            displays = available.displays
            windows = available.windows.filter { window in
                window.windowLayer == 0 && window.frame.width > 1 && window.frame.height > 1
                    && window.owningApplication != nil
                    && window.owningApplication?.bundleIdentifier != Bundle.main.bundleIdentifier
            }
        } catch {
            if visible && !Task.isCancelled { self.error = "No se pudo abrir el selector. \(error.localizedDescription)" }
        }
    }

    private func capture() async {
        guard visible, !busy, let selected else { return }
        let filter: SCContentFilter
        let name: String
        switch selected {
        case .window(let id):
            guard let window = windows.first(where: { $0.windowID == id }) else { return }
            filter = SCContentFilter(desktopIndependentWindow: window)
            name = "Captura de ventana"
        case .screen(let id):
            guard let display = displays.first(where: { $0.displayID == id }) else { return }
            filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            name = "Captura de pantalla"
        }
        busy = true
        defer { busy = false }
        do {
            let configuration = SCScreenshotConfiguration()
            let size = filter.contentRect.size
            let scale = min(CGFloat(filter.pointPixelScale), 1024 / max(1, size.width, size.height))
            configuration.width = max(1, Int(size.width * scale))
            configuration.height = max(1, Int(size.height * scale))
            configuration.showsCursor = false
            configuration.ignoreShadows = true
            let output = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: configuration)
            guard visible else { return }
            guard let image = output.sdrImage else { throw ChatError("La captura está vacía.") }
            onCapture(try ChatImage(image: image, name: name))
        } catch {
            guard visible else { return }
            self.selected = nil
            self.error = "No se pudo capturar. \(error.localizedDescription)"
        }
    }
}
