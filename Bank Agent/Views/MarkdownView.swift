//
//  MarkdownView.swift
//  Bank Agent
//
//  SwiftUI renderer for the dependency-free Markdown subset used by assistant answers.
//

import SwiftUI

struct MarkdownView: View {
    let content: String

    var body: some View {
        let blocks = MarkdownParser.parse(content)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inline(text))
                .font(headingFont(level))
                .foregroundStyle(Color.primaryText)
                .padding(.top, level <= 2 ? 4 : 2)
                .fixedSize(horizontal: false, vertical: true)

        case .paragraph(let text):
            Text(inline(text))
                .font(.subheadline)
                .foregroundStyle(Color.primaryText)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .list(let ordered, let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ordered ? "\(index + 1)." : "•")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.brand)
                        Text(inline(item))
                            .font(.subheadline)
                            .foregroundStyle(Color.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

        case .code(let language, let text):
            VStack(alignment: .leading, spacing: 4) {
                if !language.isEmpty {
                    Text(language)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.secondaryText)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(text)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Color.primaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.brandSoft.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

        case .quote(let text):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.brand)
                    .frame(width: 3)
                Text(inline(text))
                    .font(.subheadline)
                    .italic()
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

        case .table(let headers, let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                    GridRow {
                        ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                            Text(inline(header))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.brand)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    Divider()
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(inline(cell))
                                    .font(.caption)
                                    .foregroundStyle(Color.primaryText)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                }
                .padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.appBackground.opacity(0.8), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

        case .rule:
            Divider()
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3.bold()
        case 2: return .headline
        case 3: return .subheadline.bold()
        default: return .footnote.bold()
        }
    }

    private func inline(_ text: String) -> AttributedString {
        var result = AttributedString()
        for token in MarkdownParser.parseInline(text) {
            switch token {
            case .text(let value):
                result += AttributedString(value)
            case .strong(let value):
                var attr = AttributedString(value)
                attr.inlinePresentationIntent = .stronglyEmphasized
                result += attr
            case .em(let value):
                var attr = AttributedString(value)
                attr.inlinePresentationIntent = .emphasized
                result += attr
            case .code(let value):
                var attr = AttributedString(value)
                attr.inlinePresentationIntent = .code
                attr.backgroundColor = Color.brandSoft.opacity(0.6)
                result += attr
            case .link(let label, let href):
                var attr = AttributedString(label)
                attr.foregroundColor = Color.brand
                attr.underlineStyle = .single
                if let url = URL(string: href) { attr.link = url }
                result += attr
            }
        }
        return result
    }
}
