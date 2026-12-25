import SwiftUI

/// A bookmark or a page visited before that matches what's being typed.
struct Suggestion: Identifiable, Equatable {
    let title: String
    let url: URL
    let isBookmark: Bool
    var id: String { url.absoluteString }
}

/// Matches shown above the address bar while typing. They come from this phone only.
struct SuggestionList: View {
    let suggestions: [Suggestion]
    let onPick: (Suggestion) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(suggestions) { s in
                Button { onPick(s) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: s.isBookmark ? "bookmark" : "clock")
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                            .accessibilityLabel(s.isBookmark ? "Bookmark" : "History")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.title.isEmpty ? s.url.absoluteString : s.title).font(.callout)
                            Text(s.url.host() ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if s != suggestions.last { Divider().padding(.leading, 48) }
            }
        }
        .padding(.vertical, 4)
        // The glass goes behind the rows. Applied to them directly, it swallows their taps.
        .background { Color.clear.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24)) }
        .padding(.horizontal, 12)
    }
}
