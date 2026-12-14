import SwiftUI

// MARK: - Country

/// Countries as ISO 3166-1 alpha-2 codes, named in the phone's language.
///
/// Only the code is stored (`users.home_country`); the name is worked out on
/// the device, so a German phone shows "Polen" and an English one "Poland" for
/// the same row.
enum Country {
    struct Entry: Identifiable, Hashable {
        let code: String
        let name: String
        var id: String { code }
        var flag: String { Country.flag(code) }
    }

    /// Codes in `isoRegions` that are groupings or placeholders, not countries.
    private static let notCountries: Set<String> = ["EU", "EZ", "UN", "QO", "XA", "XB", "ZZ"]

    static let all: [Entry] = Locale.Region.isoRegions
        .map(\.identifier)
        .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) && !Country.notCountries.contains($0) }
        .compactMap { code in Country.name(for: code).map { Entry(code: code, name: $0) } }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

    static func name(for code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        return Locale.current.localizedString(forRegionCode: code)
    }

    /// The phone's region, offered as a one-tap suggestion. Never saved unless
    /// the person taps it: being asked and then finding an answer already filled
    /// in is the same problem as the "Warsaw" everybody used to get.
    static var suggested: Entry? {
        guard let code = Locale.current.region?.identifier,
              code.count == 2, !notCountries.contains(code),
              let name = name(for: code) else { return nil }
        return Entry(code: code, name: name)
    }

    /// "PL" → 🇵🇱, from the two regional indicator symbols.
    static func flag(_ code: String) -> String {
        var scalars = String.UnicodeScalarView()
        for letter in code.uppercased().unicodeScalars {
            guard let symbol = Unicode.Scalar(0x1F1E6 + letter.value - 65) else { return "" }
            scalars.append(symbol)
        }
        return String(scalars)
    }
}

// MARK: - CountryPickerSheet

/// Searchable list of countries. Used in onboarding and in Settings.
struct CountryPickerSheet: View {
    @Binding var selection: String?
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var results: [Country.Entry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Country.all }
        return Country.all.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.code.caseInsensitiveCompare(q) == .orderedSame
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty {
                    if selection != nil {
                        Section {
                            Button("Prefer not to say") {
                                selection = nil
                                dismiss()
                            }
                        }
                    }
                    if let suggested = Country.suggested {
                        Section("Suggested") { row(suggested) }
                    }
                }
                Section {
                    ForEach(results) { row($0) }
                }
            }
            .searchable(text: $query,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search countries")
            .navigationTitle("Where are you based?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func row(_ entry: Country.Entry) -> some View {
        Button {
            selection = entry.code
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Text(entry.flag)
                Text(entry.name).foregroundColor(.primary)
                Spacer()
                if selection == entry.code {
                    Image(systemName: "checkmark").foregroundColor(.accentColor)
                }
            }
        }
    }
}
