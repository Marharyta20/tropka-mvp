import Foundation

// MARK: - DraftStop

/// A stop while it is being edited. Unlike `Stop` it has no database id yet and
/// its time/notes are mutable — those are exactly the two things the author fills in.
struct DraftStop: Identifiable, Equatable {
    let id: UUID
    let placeID: Int
    let name: String
    let photoURL: URL?
    var timeSpent: Int
    var notes: String

    init(id: UUID = UUID(),
         placeID: Int,
         name: String,
         photoURL: URL? = nil,
         timeSpent: Int = 30,
         notes: String = "") {
        self.id = id
        self.placeID = placeID
        self.name = name
        self.photoURL = photoURL
        self.timeSpent = timeSpent
        self.notes = notes
    }

    /// Rebuilds a draft stop from a saved one, for the edit flow.
    init(stop: Stop) {
        self.init(placeID: stop.placeID,
                  name: stop.name,
                  photoURL: stop.photoURL,
                  timeSpent: stop.timeSpent,
                  notes: stop.notes ?? "")
    }
}
