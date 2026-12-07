import SwiftUI
import SwiftMath

struct MathResponse: View {
    let text: String

    enum Block: Equatable {
        case prose(String)
        case formula(String)
        case code(String)
    }

    private static let blocksPattern = try! NSRegularExpression(
        pattern: #"(?m)^([ \t]*)(`{3,})[^`\r\n]*\r?\n([\s\S]*?)(?:^[ \t]*\2`*[ \t]*\r?$|\z)|`[^`\n]+`|\\\[([\s\S]+?)\\\]|\$\$([\s\S]+?)\$\$"#
    )
    private static let inlinePattern = try! NSRegularExpression(
        pattern: #"`[^`\n]+`|\\\(([^\n]+?)\\\)|(?<![\\$])\$(?![\s$])([^$\n]+?)(?<!\s)\$(?!\d)"#
    )

    var body: some View {
        let content = Self.blocks(in: text)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(content.indices, id: \.self) { index in
                switch content[index] {
                case .prose(let markdown):
                    prose(markdown)
                case .formula(let latex):
                    if let (image, _) = equation(latex, inline: false) {
                        ScrollView(.horizontal) {
                            Image(nsImage: image)
                                .accessibilityLabel("Fórmula: \(latex)")
                                .padding(.vertical, 3)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(verbatim: latex).font(.body.monospaced()).textSelection(.enabled)
                    }
                case .code(let code):
                    ScrollView(.horizontal) {
                        Text(verbatim: code).font(.body.monospaced()).textSelection(.enabled)
                            .padding(10)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    static func blocks(in text: String) -> [Block] {
        var result: [Block] = []
        var cursor = text.startIndex
        for match in Self.blocksPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let full = Range(match.range, in: text) else { continue }
            func value(_ capture: Int) -> String? {
                Range(match.range(at: capture), in: text).map { String(text[$0]) }
            }
            guard value(3) != nil || value(4) != nil || value(5) != nil else { continue }
            if cursor < full.lowerBound { result.append(.prose(String(text[cursor..<full.lowerBound]))) }
            if let code = value(3), let indent = value(1) {
                let body = code.hasSuffix("\n") || code.hasSuffix("\r\n") ? String(code.dropLast()) : code
                let lines = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
                result.append(.code(lines.map { $0.hasPrefix(indent) ? String($0.dropFirst(indent.count)) : $0 }
                    .joined(separator: "\n")))
            } else if let math = value(4) ?? value(5) {
                result.append(.formula(math.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            cursor = full.upperBound
        }
        if cursor < text.endIndex { result.append(.prose(String(text[cursor...]))) }
        return result
    }

    private func prose(_ markdown: String) -> some View {
        let lines = markdown.trimmingCharacters(in: .newlines).components(separatedBy: .newlines)
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                if let heading = line.wholeMatch(of: /[ ]{0,3}(#{1,6})[ \t]+(.+?)(?:[ \t]+#+[ \t]*)?/) {
                    inline(String(heading.2))
                        .font(heading.1.count == 1 ? .title2.bold() : heading.1.count == 2 ? .title3.bold() : .headline)
                        .accessibilityAddTraits(.isHeader)
                } else if let item = line.wholeMatch(of: /([ \t]*)([-+*]|[0-9]{1,9}[.)])[ \t]+(.+)/) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(verbatim: item.2.count == 1 ? "•" : String(item.2))
                        inline(String(item.3))
                    }
                    .padding(.leading, CGFloat(min(24, item.1.count * 3)))
                } else if line.isEmpty {
                    Color.clear.frame(height: 3).accessibilityHidden(true)
                } else {
                    inline(line)
                }
            }
        }
        .lineSpacing(4)
        .textSelection(.enabled)
    }

    private func inline(_ line: String) -> Text {
        var markdown = line
        var replacements: [(String, Text)] = []
        for match in Self.inlinePattern.matches(in: line, range: NSRange(line.startIndex..., in: line)).reversed() {
            guard let range = Range(match.range, in: line),
                  let math = Range(match.range(at: 1), in: line) ?? Range(match.range(at: 2), in: line) else { continue }
            let latex = String(line[math])
            let replacement = if let (image, descent) = equation(latex, inline: true) {
                Text(Image(nsImage: image)).baselineOffset(-descent)
            } else {
                Text(verbatim: String(line[range]))
            }
            var marker = "ToriiFormula\(replacements.count)Z"
            while line.contains(marker) { marker += "Z" }
            if let target = Range(match.range, in: markdown) {
                markdown.replaceSubrange(target, with: marker)
            }
            replacements.append((marker, replacement))
        }
        var attributed = (try? AttributedString(markdown: markdown,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(markdown)
        var rendered = Text(verbatim: "")
        for (marker, replacement) in replacements.reversed() {
            guard let range = attributed.range(of: marker) else { continue }
            let before = Text(AttributedString(attributed[..<range.lowerBound]))
            rendered = Text("\(rendered)\(before)\(replacement)")
            attributed = AttributedString(attributed[range.upperBound...])
        }
        return Text("\(rendered)\(Text(attributed))")
    }

    private func equation(_ latex: String, inline: Bool) -> (NSImage, CGFloat)? {
        guard !latex.isEmpty, latex.utf8.count <= 2000 else { return nil }
        var formula = MathImage(latex: Self.supportedLatex(latex), fontSize: inline ? 14 : 18, textColor: .labelColor,
                                labelMode: inline ? .text : .display)
        let (_, image, layout) = formula.asImage()
        guard let image else { return nil }
        return (image, layout?.descent ?? 0)
    }

    static func supportedLatex(_ latex: String) -> String {
        latex.replacingOccurrences(of: #"\\implies(?![A-Za-z])"#, with: #"\\Longrightarrow"#, options: .regularExpression)
    }
}
