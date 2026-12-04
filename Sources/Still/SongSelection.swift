import Combine
import SwiftUI

@MainActor
final class SongSelection: ObservableObject {
    @Published private var storedIDs: Set<String> = []
    let programmaticChanges = PassthroughSubject<Set<String>, Never>()

    var ids: Set<String> {
        get { storedIDs }
        set {
            guard newValue != storedIDs else { return }
            storedIDs = newValue
            programmaticChanges.send(newValue)
        }
    }

    func updateFromTable(_ ids: Set<String>) {
        // The table has already painted this selection.
        if ids != storedIDs { storedIDs = ids }
    }
}
