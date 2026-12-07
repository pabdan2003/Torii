import AppKit
import Observation
import SwiftUI

enum KitsuneMood: Equatable {
    case resting, thinking, responding, listening, confused, asleep

    var label: String {
        switch self {
        case .resting: "En reposo"
        case .thinking: "Pensando…"
        case .responding: "Respondiendo…"
        case .listening: "Esperando tu mensaje"
        case .confused: "Algo salió mal"
        case .asleep: "Durmiendo…"
        }
    }
}

@MainActor
@Observable
final class KitsunePet {
    private(set) var mood: KitsuneMood = .resting
    private(set) var isVisible = false
    var activity: String?
    private var chatMood: KitsuneMood = .resting
    private var manualSleep = false
    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var reaction: Task<Void, Never>?

    var status: String {
        if mood == chatMood, mood != .asleep, let activity { return activity }
        return mood.label
    }

    func show(_ visible: Bool, onHide: @escaping () -> Void) {
        isVisible = visible
        if !visible {
            panel?.orderOut(nil)
            return
        }
        if let panel {
            panel.orderFrontRegardless()
            return
        }
        let rect = CGRect(origin: .zero, size: KitsuneArtwork.size)
        let window = KitsunePanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        window.title = "Mascota Torii"
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isFloatingPanel = true
        window.level = .floating
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.contentView = KitsuneHost(rootView: KitsuneArtwork(pet: self, onHide: onHide))
        window.didClick = { [weak self] in self?.toggleSleep() }
        if let screen = NSScreen.main?.visibleFrame,
           !window.setFrameUsingName(KitsunePanel.placement, force: true) {
            window.setFrameOrigin(CGPoint(x: screen.maxX - rect.width - 22, y: screen.minY + 20))
        }
        window.setContentSize(rect.size)
        window.ensureVisible()
        panel = window
        window.orderFrontRegardless()
    }

    func follow(_ state: KitsuneMood) {
        chatMood = state
        if reaction == nil, !manualSleep { mood = state }
    }

    func react(_ state: KitsuneMood) {
        guard !manualSleep else { return }
        reaction?.cancel()
        mood = state
        reaction = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.6)) }
            catch { return }
            guard let self else { return }
            mood = chatMood
            reaction = nil
        }
    }

    func toggleSleep() {
        reaction?.cancel()
        reaction = nil
        if mood == .asleep {
            manualSleep = false
            react(.resting)
        } else {
            manualSleep.toggle()
            mood = manualSleep ? .asleep : chatMood
        }
    }

    func openTorii() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }
}

private final class KitsunePanel: NSPanel {
    static let placement = "Torii.Kitsune.placement"
    var didClick: (() -> Void)?
    private var press: (pointer: CGPoint, origin: CGPoint)?
    private var moved = false

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown where !event.modifierFlags.contains(.control):
            press = (NSEvent.mouseLocation, frame.origin)
            moved = false
        case .leftMouseDragged:
            guard let press else { return super.sendEvent(event) }
            let pointer = NSEvent.mouseLocation
            let dx = pointer.x - press.pointer.x
            let dy = pointer.y - press.pointer.y
            guard moved || abs(dx) + abs(dy) >= 3 else { return }
            moved = true
            setFrameOrigin(CGPoint(x: press.origin.x + dx, y: press.origin.y + dy))
        case .leftMouseUp:
            guard press != nil else { return super.sendEvent(event) }
            press = nil
            if moved {
                ensureVisible()
                saveFrame(usingName: Self.placement)
            } else {
                didClick?()
            }
        default:
            super.sendEvent(event)
        }
    }

    func ensureVisible() {
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        setFrameOrigin(CGPoint(
            x: min(max(frame.minX, visible.minX), max(visible.minX, visible.maxX - frame.width)),
            y: min(max(frame.minY, visible.minY), max(visible.minY, visible.maxY - frame.height))
        ))
    }
}

private final class KitsuneHost: NSHostingView<KitsuneArtwork> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }
}

private struct KitsuneArtwork: View {
    private static let portraitSize = CGSize(width: 184, height: 174)
    static let size = CGSize(width: portraitSize.width, height: portraitSize.height + 36)
    let pet: KitsunePet
    let onHide: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static func load(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "PetArtwork")
            .flatMap { NSImage(contentsOf: $0) }
            ?? Bundle.main.url(forResource: name, withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    }

    private static let original = load("Kitsune")
    private static let expression = load("KitsuneExpression")
    private let ink = Color(red: 0.21, green: 0.017, blue: 0.031)

    var body: some View {
        let mood = pet.mood
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Text(pet.status)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(.primary.opacity(0.14)) }
                Image(systemName: "triangle.fill")
                    .font(.system(size: 8))
                    .rotationEffect(.degrees(180))
                    .foregroundStyle(.regularMaterial)
            }
            .frame(height: 36)
            .offset(x: -10)

            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduceMotion || !pet.isVisible)) { time in
                let t = reduceMotion ? 0 : time.date.timeIntervalSinceReferenceDate
                let breath = reduceMotion ? 0 : sin(t * (mood == .asleep ? 1.45 : 1.85))
                Canvas { context, size in
                    draw(context, size: size, mood: mood, time: t)
                }
                .rotationEffect(.degrees(mood == .asleep ? -7 : mood == .confused ? 7 : mood == .listening ? -3 : 0))
                .scaleEffect(x: 1 + breath * 0.008, y: 1 + breath * 0.024, anchor: UnitPoint(x: 0.45, y: 0.87))
            }
            .frame(width: Self.portraitSize.width, height: Self.portraitSize.height)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .shadow(color: .black.opacity(0.3), radius: 5, y: 3)
        .contextMenu {
            Button("Abrir Torii", action: pet.openTorii)
            Button(pet.mood == .asleep ? "Despertar" : "Dormir", action: pet.toggleSleep)
            Button("Ocultar mascota", action: onHide)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mascota Torii")
        .accessibilityValue(pet.status)
        .accessibilityAction(named: Text("Dormir o despertar"), pet.toggleSleep)
        .accessibilityAction(named: Text("Abrir Torii"), pet.openTorii)
    }

    private func draw(_ context: GraphicsContext, size: CGSize, mood: KitsuneMood, time: Double) {
        drawBody(context, mood: mood, time: time)
        guard let original = Self.original else { return }
        let head = CGRect(x: 5, y: -16, width: 150, height: 150)
        let fox = context.resolve(Image(nsImage: original))
        if mood == .thinking && !reduceMotion {
            let split = head.minY + head.height * 0.352
            var face = context
            face.clip(to: Path(CGRect(x: 0, y: split, width: size.width, height: size.height - split)))
            face.draw(fox, in: head)
            for side in [-1.0, 1.0] {
                let pivotX = head.midX + head.width * 0.14 * side
                var ear = context
                ear.translateBy(x: pivotX, y: split + 2)
                ear.rotate(by: .radians(sin(time * 2.4 + side * 0.8) * 0.048))
                ear.translateBy(x: -pivotX, y: -split - 2)
                ear.clip(to: Path(CGRect(x: side < 0 ? head.minX : head.midX, y: 0,
                                         width: head.width / 2, height: split + 2.5)))
                ear.draw(fox, in: head)
            }
        } else {
            context.draw(fox, in: head)
        }

        guard mood == .responding || mood == .confused || mood == .asleep, let expression = Self.expression else { return }
        // Only the mouth is replaced. The original eyes and nose are in the shared head layer.
        var mouth = context
        mouth.clip(to: Path(CGRect(x: head.midX - 11, y: head.minY + head.height * 0.689, width: 22, height: 6.8)))
        mouth.draw(context.resolve(Image(nsImage: expression)), in: head)
        let center = CGPoint(x: head.midX, y: head.minY + head.height * 0.708)
        if mood == .confused {
            let line = Path {
                $0.move(to: CGPoint(x: center.x - 4.4, y: center.y))
                $0.addQuadCurve(to: CGPoint(x: center.x + 4.8, y: center.y + 1),
                                control: CGPoint(x: center.x + 0.3, y: center.y - 3))
            }
            context.stroke(line, with: .color(ink), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        } else {
            let height = mood == .asleep ? 2 : 2.2 + (sin(time * 11) + 1) * 1.7
            let width = mood == .asleep ? 3.3 : 6.2
            context.fill(Path(ellipseIn: CGRect(x: center.x - width / 2, y: center.y - height / 2,
                                                width: width, height: height)), with: .color(ink))
        }
    }

    private func drawBody(_ context: GraphicsContext, mood: KitsuneMood, time: Double) {
        let cream = Color(red: 0.984, green: 0.933, blue: 0.891)
        let rust = Color(red: 0.84, green: 0.12, blue: 0.067)
        let darkRust = Color(red: 0.63, green: 0.07, blue: 0.052)
        let amber = Color(red: 0.92, green: 0.18, blue: 0.073)
        context.fill(Path(ellipseIn: CGRect(x: 43, y: 151, width: 113, height: 12)), with: .color(ink.opacity(0.2)))
        var tails = context
        if (mood == .thinking || mood == .responding) && !reduceMotion {
            tails.translateBy(x: 100, y: 145)
            tails.rotate(by: .radians(sin(time * 2.2) * 0.052))
            tails.translateBy(x: -100, y: -145)
        }
        let backTail = Path {
            $0.move(to: CGPoint(x: 100, y: 149))
            $0.addCurve(to: CGPoint(x: 146, y: 65), control1: CGPoint(x: 96, y: 122), control2: CGPoint(x: 152, y: 116))
            $0.addCurve(to: CGPoint(x: 164, y: 110), control1: CGPoint(x: 164, y: 76), control2: CGPoint(x: 173, y: 96))
            $0.addQuadCurve(to: CGPoint(x: 100, y: 149), control: CGPoint(x: 155, y: 151))
        }
        tails.fill(backTail, with: .color(darkRust))
        var backTip = tails
        backTip.clip(to: backTail)
        backTip.fill(Path {
            $0.move(to: CGPoint(x: 130, y: 64))
            $0.addLine(to: CGPoint(x: 177, y: 61))
            $0.addLine(to: CGPoint(x: 178, y: 98))
            $0.addQuadCurve(to: CGPoint(x: 139, y: 95), control: CGPoint(x: 155, y: 85))
            $0.closeSubpath()
        }, with: .color(cream))
        let sweepingTail = Path {
            $0.move(to: CGPoint(x: 101, y: 151))
            $0.addCurve(to: CGPoint(x: 178, y: 103), control1: CGPoint(x: 118, y: 121), control2: CGPoint(x: 165, y: 133))
            $0.addCurve(to: CGPoint(x: 126, y: 158), control1: CGPoint(x: 183, y: 134), control2: CGPoint(x: 160, y: 157))
            $0.addQuadCurve(to: CGPoint(x: 101, y: 151), control: CGPoint(x: 112, y: 159))
        }
        tails.fill(sweepingTail, with: .linearGradient(
            Gradient(colors: [amber, darkRust]), startPoint: CGPoint(x: 169, y: 111), endPoint: CGPoint(x: 112, y: 155)))
        var tailTip = tails
        tailTip.clip(to: sweepingTail)
        tailTip.fill(Path {
            $0.move(to: CGPoint(x: 162, y: 103))
            $0.addLine(to: CGPoint(x: 184, y: 94))
            $0.addLine(to: CGPoint(x: 183, y: 141))
            $0.addQuadCurve(to: CGPoint(x: 149, y: 132), control: CGPoint(x: 165, y: 139))
            $0.closeSubpath()
        }, with: .color(cream))

        let torso = Path {
            $0.move(to: CGPoint(x: 56, y: 98))
            $0.addQuadCurve(to: CGPoint(x: 102, y: 96), control: CGPoint(x: 81, y: 85))
            $0.addCurve(to: CGPoint(x: 109, y: 155), control1: CGPoint(x: 122, y: 109), control2: CGPoint(x: 137, y: 150))
            $0.addQuadCurve(to: CGPoint(x: 56, y: 156), control: CGPoint(x: 79, y: 160))
            $0.addCurve(to: CGPoint(x: 56, y: 98), control1: CGPoint(x: 35, y: 155), control2: CGPoint(x: 44, y: 117))
        }
        context.fill(torso, with: .linearGradient(Gradient(colors: [amber, rust, darkRust]),
                                                  startPoint: CGPoint(x: 50, y: 99), endPoint: CGPoint(x: 121, y: 159)))
        context.fill(Path {
            $0.move(to: CGPoint(x: 57, y: 104))
            $0.addQuadCurve(to: CGPoint(x: 100, y: 105), control: CGPoint(x: 79, y: 112))
            $0.addQuadCurve(to: CGPoint(x: 88, y: 145), control: CGPoint(x: 102, y: 134))
            $0.addQuadCurve(to: CGPoint(x: 69, y: 147), control: CGPoint(x: 81, y: 150))
            $0.addQuadCurve(to: CGPoint(x: 57, y: 104), control: CGPoint(x: 56, y: 127))
        }, with: .color(cream))
        for x in [54.0, 79.0] {
            context.fill(Path(roundedRect: CGRect(x: x, y: 145, width: 24, height: 15), cornerRadius: 7),
                         with: .color(cream))
            for toe in [x + 7, x + 14] {
                context.stroke(Path { $0.move(to: CGPoint(x: toe, y: 156)); $0.addLine(to: CGPoint(x: toe, y: 159)) },
                               with: .color(ink.opacity(0.35)), style: StrokeStyle(lineWidth: 0.75, lineCap: .round))
            }
        }
    }
}
