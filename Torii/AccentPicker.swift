import SwiftUI

struct AccentRGB: Equatable {
    let value: UInt32

    init?(_ text: String) {
        var hex = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.first == "#" { hex.removeFirst() }
        guard hex.utf8.count == 6, hex.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }), let value = UInt32(hex, radix: 16) else { return nil }
        self.value = value
    }

    init(hue: Double, saturation: Double, brightness: Double) {
        let sector = (hue.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * 6
        let chroma = brightness * saturation
        let second = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
        let base = brightness - chroma
        let rgb: (Double, Double, Double) = switch Int(sector) {
        case 0: (chroma, second, 0)
        case 1: (second, chroma, 0)
        case 2: (0, chroma, second)
        case 3: (0, second, chroma)
        case 4: (second, 0, chroma)
        default: (chroma, 0, second)
        }
        func byte(_ channel: Double) -> UInt32 {
            UInt32((min(1, max(0, base + channel)) * 255).rounded())
        }
        value = (byte(rgb.0) << 16) | (byte(rgb.1) << 8) | byte(rgb.2)
    }

    static let standard = AccentRGB("#E46A45")!
    var hex: String { String(format: "#%06X", value) }

    private var red: Double { Double((value >> 16) & 255) / 255 }
    private var green: Double { Double((value >> 8) & 255) / 255 }
    private var blue: Double { Double(value & 255) / 255 }
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
    var hsv: (hue: Double, saturation: Double, brightness: Double) {
        let maxValue = max(red, green, blue)
        let delta = maxValue - min(red, green, blue)
        guard delta > 0 else { return (0, 0, maxValue) }
        let sector: Double
        if maxValue == red { sector = (green - blue) / delta }
        else if maxValue == green { sector = 2 + (blue - red) / delta }
        else { sector = 4 + (red - green) / delta }
        let hue = (sector / 6 + 1).truncatingRemainder(dividingBy: 1)
        return (hue, delta / maxValue, maxValue)
    }
}

struct AccentPicker: View {
    @Binding var selection: AccentRGB
    @State private var hex = ""
    @State private var hue = 0.0
    @State private var saturation = 0.0
    @State private var brightness = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Color de acento", systemImage: "paintpalette")
                .font(.headline)

            wheel
                .frame(width: 164, height: 164)
                .frame(maxWidth: .infinity)

            Slider(value: $brightness, in: 0...1) { Text("Brillo") }
                .onChange(of: brightness) { applyWheel() }

            HStack {
                Circle().fill(selection.color).frame(width: 24, height: 24)
                    .overlay { Circle().strokeBorder(.primary.opacity(0.2)) }
                    .accessibilityHidden(true)
                TextField("Hexadecimal", text: $hex, prompt: Text("#RRGGBB"))
                    .font(.body.monospaced())
                    .onChange(of: hex) { _, value in
                        if let next = AccentRGB(value), next != selection {
                            selection = next
                            loadWheel(next)
                        }
                    }
                    .onSubmit { if let next = AccentRGB(hex) { hex = next.hex } }
                Button("Restablecer") {
                    selection = .standard
                    hex = selection.hex
                    loadWheel(selection)
                }
            }
            if AccentRGB(hex) == nil {
                Text("Escribe seis dígitos hexadecimales.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(17)
        .frame(width: 270)
        .onAppear {
            hex = selection.hex
            loadWheel(selection)
        }
    }

    private var wheel: some View {
        GeometryReader { geometry in
            let radius = geometry.size.width / 2
            let angle = hue * 2 * Double.pi
            let colors = (0...72).map { Color(hue: Double($0) / 72, saturation: 1, brightness: brightness) }
            Circle()
                .fill(AngularGradient(colors: colors, center: .center))
                .overlay {
                    Circle().fill(RadialGradient(
                        colors: [Color(white: brightness), Color(white: brightness).opacity(0)],
                        center: .center, startRadius: 0, endRadius: radius
                    ))
                }
                .overlay {
                    Circle()
                        .fill(selection.color)
                        .strokeBorder(.white, lineWidth: 2)
                        .frame(width: 15, height: 15)
                        .shadow(radius: 2)
                        .position(x: radius + cos(angle) * saturation * radius,
                                  y: radius + sin(angle) * saturation * radius)
                        .allowsHitTesting(false)
                }
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let x = drag.location.x - radius
                    let y = drag.location.y - radius
                    hue = (atan2(y, x) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
                    saturation = min(1, hypot(x, y) / radius)
                    applyWheel()
                })
                .accessibilityLabel("Rueda de color")
                .accessibilityValue(selection.hex)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: hue = (hue + 0.02).truncatingRemainder(dividingBy: 1)
                    case .decrement: hue = (hue + 0.98).truncatingRemainder(dividingBy: 1)
                    @unknown default: return
                    }
                    if saturation == 0 { saturation = 1 }
                    applyWheel()
                }
        }
    }

    private func applyWheel() {
        let next = AccentRGB(hue: hue, saturation: saturation, brightness: brightness)
        if next != selection {
            selection = next
            hex = next.hex
        }
    }

    private func loadWheel(_ color: AccentRGB) {
        let hsv = color.hsv
        hue = hsv.hue
        saturation = hsv.saturation
        brightness = hsv.brightness
    }
}
