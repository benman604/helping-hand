import SwiftUI

/// What Claude writes in the step guide. It may use bold and code, and mark what to do at a shape
/// with that shape's number, written like a link: `[Open Materials](1), then ...`
struct Instruction {
    struct Piece {
        var text: AttributedString
        /// The shape it is about, if any.
        let step: Int?
    }

    private(set) var pieces: [Piece] = []

    init(_ markdown: String) {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let text = (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
        for (link, range) in text.runs[\.link] {
            var piece = AttributedString(text[range])
            piece.link = nil
            // There are only symbols for these.
            let step = link.flatMap { Int($0.absoluteString) }.flatMap { (1...50).contains($0) ? $0 : nil }
            pieces.append(Piece(text: piece, step: step))
        }
    }

    var steps: Set<Int> { Set(pieces.compactMap(\.step)) }
}

/// Flows like normal text, but what belongs to a shape on the canvas gets its number and an underline,
/// and lights up together with it.
struct InstructionText: View {
    let instruction: Instruction
    /// The shapes on the canvas.
    let shapes: Set<Int>

    @EnvironmentObject private var hover: BarHover

    var body: some View {
        instruction.pieces.reduce(Text(verbatim: "")) { Text("\($0)\(text(of: $1))") }
            .onPreferenceChange(Text.LayoutKey.self) { layouts in
                let areas = layouts.flatMap(\.layout).flatMap { $0 }.compactMap { run in
                    run[StepAttribute.self].map { BarHover.StepArea(step: $0.step, frame: run.typographicBounds.rect) }
                }
                MainActor.assumeIsolated { hover.stepAreas = areas }
            }
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { hover.stepOrigin = $0 }
    }

    /// Without numbers.
    static func plain(_ markdown: String) -> Text {
        Text(Instruction(markdown).pieces.reduce(into: AttributedString()) { $0 += $1.text })
    }

    private func text(of piece: Instruction.Piece) -> Text {
        guard let step = piece.step, shapes.contains(step) else { return Text(piece.text) }
        let isLit = hover.step == step || hover.shapeStep == step
        let number = Text(Image(systemName: "\(step).circle\(isLit ? ".fill" : "")"))
        let words = Text(piece.text).underline(pattern: isLit ? .solid : .dot)
        // The space keeps the number on the same line as the first word.
        let text = Text("\(number)\(Text(verbatim: "\u{a0}"))\(words)").customAttribute(StepAttribute(step: step))
        return isLit ? text.foregroundStyle(.orange) : text
    }
}

/// Finds the text again once it is laid out.
private struct StepAttribute: TextAttribute {
    let step: Int
}
