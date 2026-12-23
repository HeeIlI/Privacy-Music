import SwiftUI

/// Whether Home is being arranged. Kept apart from the draft: the pager and the root watch only this, so they are
/// not redrawn while tiles move.
@MainActor final class HomeEditRequest: ObservableObject {
    static let shared = HomeEditRequest()
    @Published var active = false
    /// Goes up when Settings asks for the mode: the tabs return to their first pages and Home opens it.
    @Published private(set) var count = 0
    private var pending = false

    func ask() {
        pending = true
        count += 1
    }

    func take() -> Bool {
        defer { pending = false }
        return pending
    }
}

/// The draft of the arrangement while the mode is on.
@MainActor final class HomeEditSession: ObservableObject {
    static let shared = HomeEditSession()
    @Published var draft = HomeEditDraft()
    /// What "As it was" replaced, for as long as it can be taken back.
    @Published var undo: HomeEditDraft?
    /// What "Done" saved, for Home to assign through its own storage.
    @Published private(set) var written: [String: String] = [:]
    /// Set by the button at the end of the page: the mode opens with its top in view.
    var toTop = false
    private var initial = HomeEditDraft()
    private var automatic: [HomeTile] = []

    func begin(automaticTiles: [HomeTile], defaults: UserDefaults = .standard) {
        guard !HomeEditRequest.shared.active else { return }
        automatic = automaticTiles
        initial = HomeEditDraft(tiles: defaults.string(forKey: HomeTiles.key) ?? "",
                                order: defaults.string(forKey: Customize.sectionsKey) ?? "",
                                hidden: defaults.string(forKey: Customize.hiddenKey) ?? "",
                                styles: defaults.string(forKey: HomeTiles.styleKey) ?? "",
                                automaticTiles: automaticTiles)
        draft = initial
        undo = nil
        written = [:]
        HomeEditRequest.shared.active = true
    }

    /// "Done", and every way out of the mode.
    func finish(defaults: UserDefaults = .standard) {
        guard HomeEditRequest.shared.active else { return }
        let changes = draft.changes(from: initial)
        for (key, value) in changes { defaults.set(value, forKey: key) }
        written = changes
        undo = nil
        HomeEditRequest.shared.active = false
    }

    func reset() {
        undo = draft
        draft = .defaults(automatic)
    }

    func restore() {
        if let undo { draft = undo }
        undo = nil
    }
}
