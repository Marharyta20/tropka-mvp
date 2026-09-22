import SwiftUI

/// Counts how many times the user has tapped the tab they are already on.
///
/// The value itself means nothing; a change is the signal. Each tab reads its own
/// count from the environment and, when it moves, goes back to its first screen.
///
/// This is the iOS convention, and the two halves of it are both deliberate:
///
/// - Switching to another tab and back keeps you where you were. Somebody who
///   opened a place, glanced at the map and came back wants the place, not to
///   find their way to it again.
/// - Tapping the tab you are already on takes you to its top. That is the
///   escape hatch — and until now the app did not have one, which is what the
///   testers ran into: they went back to Explore expecting the home screen and
///   found themselves still three screens deep with no obvious way out.
private struct TabReselectKey: EnvironmentKey {
    static let defaultValue = 0
}

extension EnvironmentValues {
    var tabReselect: Int {
        get { self[TabReselectKey.self] }
        set { self[TabReselectKey.self] = newValue }
    }
}
