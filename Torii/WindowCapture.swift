import SwiftUI
@preconcurrency import ScreenCaptureKit
import VideoToolbox

struct WindowCapture: View {
    var preferScreen: Bool
    var onCapture: (ChatImage) -> Void
    var onImport: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var capture = ScreenSelection()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Capturar pantalla o ventana").font(.title3.bold())
            Text("Elige qué compartir con Torii en el selector de macOS. Revisa la captura en el borrador antes de enviarla.")
                .foregroundStyle(.secondary)

            if let error = capture.error {
                Text(error).font(.callout)
                Text("También puedes tomar una captura con ⇧⌘4 y adjuntarla aquí.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("Adjuntar archivo…", action: onImport)
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                if capture.busy {
                    ProgressView().controlSize(.small).accessibilityLabel("Preparando captura")
                }
                Button(preferScreen ? "Elegir pantalla" : "Elegir ventana o pantalla") {
                    capture.choose(preferScreen: preferScreen, onCapture: onCapture)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(capture.busy)
            }
        }
        .padding(24)
        .frame(width: 490)
        .onDisappear { capture.close() }
    }
}

@Observable
@MainActor
private final class ScreenSelection: NSObject, SCContentSharingPickerObserver {
    private(set) var busy = false
    private(set) var error: String?
    @ObservationIgnored private var onCapture: ((ChatImage) -> Void)?
    @ObservationIgnored private var captureTask: Task<Void, Never>?

    func choose(preferScreen: Bool, onCapture: @escaping (ChatImage) -> Void) {
        guard !busy else { return }
        error = nil
        busy = true
        self.onCapture = onCapture

        let picker = SCContentSharingPicker.shared
        var options = SCContentSharingPickerConfiguration()
        options.allowedPickerModes = [.singleWindow, .singleDisplay]
        options.allowsChangingSelectedContent = false
        if let identifier = Bundle.main.bundleIdentifier { options.excludedBundleIDs = [identifier] }
        picker.defaultConfiguration = options
        picker.add(self)
        picker.isActive = true
        if preferScreen { picker.present(using: .display) }
        else { picker.present() }
    }

    func close() {
        guard busy else { return }
        captureTask?.cancel()
        captureTask = nil
        onCapture = nil
        busy = false
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in
            if captureTask == nil { close() }
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in
            guard busy, captureTask == nil else { return }
            self.error = "macOS no pudo abrir el selector de captura. \(message)"
            close()
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard busy, captureTask == nil else { return }
            captureTask = Task { await capture(filter) }
        }
    }

    private func capture(_ filter: SCContentFilter) async {
        let size = filter.contentRect.size
        let scale = min(CGFloat(filter.pointPixelScale), 1024 / max(1, size.width, size.height))
        let options = SCStreamConfiguration()
        options.width = max(1, Int(size.width * scale))
        options.height = max(1, Int(size.height * scale))
        options.showsCursor = false
        options.ignoreShadowsSingleWindow = true
        options.capturesAudio = false
        options.captureMicrophone = false
        options.pixelFormat = kCVPixelFormatType_32BGRA
        do {
            let image = try await CaptureFrame.take(from: filter, configuration: options)
            try Task.checkCancellation()
            let attachment = try ChatImage(image: image, name: filter.style == .window ? "Captura de ventana" : "Captura de pantalla")
            let completion = onCapture
            close()
            completion?(attachment)
        } catch {
            guard !Task.isCancelled else { return }
            self.error = "macOS no pudo obtener la captura. \(error.localizedDescription)"
            close()
        }
    }
}

private final class CaptureFrame: NSObject, SCStreamDelegate, SCStreamOutput, Sendable {
    private let continuation: AsyncThrowingStream<CGImage, Error>.Continuation

    private init(_ continuation: AsyncThrowingStream<CGImage, Error>.Continuation) {
        self.continuation = continuation
    }

    @MainActor
    static func take(from filter: SCContentFilter, configuration: SCStreamConfiguration) async throws -> CGImage {
        let (images, continuation) = AsyncThrowingStream<CGImage, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let output = CaptureFrame(continuation)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
        try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: DispatchQueue(label: "Torii.CaptureFrame"))
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            continuation.finish(throwing: ChatError("No llegó ninguna imagen. Elige una pantalla o una ventana visible y vuelve a intentarlo."))
        }
        defer {
            timeout.cancel()
            continuation.finish()
            try? stream.removeStreamOutput(output, type: .screen)
        }
        try await stream.startCapture()
        var iterator = images.makeAsyncIterator()
        let frame: Result<CGImage?, Error>
        do { frame = .success(try await iterator.next()) }
        catch { frame = .failure(error) }
        try? await stream.stopCapture()
        try Task.checkCancellation()
        guard let image = try frame.get() else { throw ChatError("La captura está vacía.") }
        return image
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        continuation.finish(throwing: error)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, buffer.isValid, let pixels = buffer.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let status = info[.status] as? Int, status == SCFrameStatus.complete.rawValue else { return }
        var image: CGImage?
        let result = VTCreateCGImageFromCVPixelBuffer(pixels, options: nil, imageOut: &image)
        guard result == noErr, let image else { return }
        continuation.yield(image)
        continuation.finish()
    }
}
