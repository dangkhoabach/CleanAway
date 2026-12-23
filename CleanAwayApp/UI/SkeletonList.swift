import SwiftUI

/// The rows of a list on its way: each line as tall as the text it stands
/// for, in a real list, so nothing moves when the content takes its place.
struct SkeletonList<Trailing: View>: View {
    /// Rows by section.
    var sections = [16]
    var hasHeaders = false
    var hasCheckbox = true
    let icon: CGFloat
    /// The text styles of a row's lines, from the top.
    let lines: [Font]
    @ViewBuilder let trailing: Trailing

    var body: some View {
        List {
            ForEach(sections.indices, id: \.self) { section in
                Section {
                    ForEach(0..<sections[section], id: \.self) { row(section * 3 + $0) }
                } header: {
                    if hasHeaders { line(.body, width: 150).skeleton() }
                }
            }
            .listRowSeparator(.hidden)
        }
        .scrollDisabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Loading"))
    }

    private func row(_ index: Int) -> some View {
        HStack(spacing: 10) {
            if hasCheckbox { SkeletonBlock(width: 16, height: 16) }
            // An icon leaves a margin around its picture.
            SkeletonBlock(width: icon * 0.82, height: icon * 0.82).frame(width: icon, height: icon)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(lines.indices, id: \.self) { number in
                    line(lines[number], width: 260 * SkeletonBlock.fraction(index + number * 3))
                }
            }
            Spacer()
            trailing
        }
        .skeleton()
    }

    private func line(_ font: Font, width: CGFloat) -> some View {
        Text(verbatim: " ")
            .font(font)
            .frame(width: width, alignment: .leading)
            .overlay { SkeletonBlock(height: font == .caption ? 8 : 10) }
    }
}

/// Where a size will show, in a row that is already there.
struct SkeletonAmount: View {
    var body: some View {
        SkeletonBlock(width: 52).skeleton()
    }
}

/// A large figure still being measured keeps its own shape, redacted, over
/// a made-up amount.
enum SkeletonFigure {
    static let bytes: Int64 = 29_670_000_000
}

extension View {
    func skeletonFigure() -> some View {
        redacted(reason: .placeholder).skeleton()
    }
}
