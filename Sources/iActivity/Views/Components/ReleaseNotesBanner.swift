import SwiftUI

struct AppReleaseNotes: Codable, Equatable {
    let version: String
    let build: String
    let text: String

    // Build number also changes for fixes under the same marketing version.
    var id: String { "\(version) (\(build))" }

    private static let cacheKey = "websiteReleaseNotes"

    static func cache(_ notes: Self, in defaults: UserDefaults = .standard) {
        // Keep the current and pending release so a failed installation cannot show the wrong notes.
        let recent = [notes] + cached(in: defaults).filter { $0.id != notes.id }
        if let data = try? JSONEncoder().encode(Array(recent.prefix(2))) {
            defaults.set(data, forKey: cacheKey)
        }
    }

    private static func cached(in defaults: UserDefaults) -> [Self] {
        guard let data = defaults.data(forKey: cacheKey) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    static func websiteNotes(version: String, build: String, html: String) -> Self? {
        // The CMS stores a heading and HTML bullet list. Convert to text; never load remote HTML.
        let text = String(html.prefix(32_768))
            .replacingOccurrences(of: "(?is)<h[1-6][^>]*>.*?</h[1-6]>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?i)<li[^>]*>", with: "• ", options: .regularExpression)
            .replacingOccurrences(of: "(?i)</(?:li|p|div)>|<br\\s*/?>", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        var decoded = text
        for (entity, value) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            decoded = decoded.replacingOccurrences(of: entity, with: value)
        }
        let lines = decoded.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        return Self(version: version, build: build, text: lines.joined(separator: "\n"))
    }

    static func load(from bundle: Bundle = .main, defaults: UserDefaults = .standard) -> Self? {
        guard let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return nil }
        if let notes = cached(in: defaults).first(where: { $0.version == version && $0.build == build }) {
            return notes
        }
        guard let url = bundle.url(forResource: "ReleaseNotes", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return Self(version: version, build: build, text: text)
    }
}

struct ReleaseNotesBanner: View {
    let notes: AppReleaseNotes
    let dismiss: () -> Void
    @State private var expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("What's new in \(notes.version)")
                    .font(.callout.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: dismiss) { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss release notes")
                    .help("Dismiss release notes for this version")
            }
            DisclosureGroup("Release notes", isExpanded: $expanded) {
                ScrollView {
                    Text(verbatim: notes.text)
                        .font(.caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(.top, 4)
                }
                .frame(height: 90)
            }
            .font(.caption)
        }
        .cardSurface(padding: 10)
    }
}
