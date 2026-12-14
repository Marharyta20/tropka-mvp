import SwiftUI

/// The title of a top-level tab, drawn the same way on every tab.
///
/// Explore put its name in the toolbar in rounded bold, on one inline row with
/// the search field right under it; Tips used a system large title, which sits
/// lower, in a different font, and pushes the search field down. Switching
/// between the two tabs made everything jump. Each tab root now uses this, with
/// `.navigationBarTitleDisplayMode(.inline)` and no `navigationTitle`.
///
/// Set in the rounded bold the sign-in screen uses for the mark, in the plain
/// text colour. Not coral: coral is the error colour in this app. Not blue
/// either, because blue in iOS means "you can tap this" and a title is not a
/// button.
///
/// Two branches for one reason: iOS 26 draws every toolbar item on a glass
/// capsule, which around a word rather than a control reads as a button nobody
/// can press. `sharedBackgroundVisibility` turns it off and does not exist
/// before 26, where there is no capsule to turn off.
struct TabTitle: ToolbarContent {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { label }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { label }
        }
    }

    private var label: some View {
        Text(text)
            .font(.system(size: 26, weight: .bold, design: .rounded))
            .foregroundStyle(Color.primary)
            // The toolbar proposes a width, and at this size a word does not fit
            // it — SwiftUI truncated "Tropka" to "T…". `fixedSize` takes the
            // width the word actually needs.
            .fixedSize()
            .accessibilityAddTraits(.isHeader)
    }
}
