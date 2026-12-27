import Foundation
import SwiftUI

struct PhoneProfile: Codable, Identifiable, Hashable {
    let id: String
    var name: String

    static var currentID: String { UserDefaults.standard.string(forKey: "phone.profile") ?? "main" }
    static var currentDirectory: URL { directory(for: currentID) }
    static func directory(for id: String) -> URL {
        guard let uuid = UUID(uuidString: id) else { return Storage.root }
        return Storage.root.appendingPathComponent("Profiles", isDirectory: true)
            .appendingPathComponent(uuid.uuidString, isDirectory: true)
    }
}

@MainActor
final class ProfileStore: ObservableObject {
    static let shared = ProfileStore()
    @Published private(set) var profiles: [PhoneProfile]
    @Published private(set) var active: String
    @Published private(set) var library: MusicLibrary
    @Published var error: String?
    var currentName: String { profiles.first { $0.id == active }?.name ?? "Privacy Music" }
    private let registry = Storage.root.appendingPathComponent("profiles.json")

    nonisolated static func readProfiles(_ url: URL) throws -> [PhoneProfile] {
        if let profiles = try Storage.read([PhoneProfile].self, from: url) {
            let ids = profiles.map(\.id)
            guard ids.contains("main"), Set(ids.map { $0.lowercased() }).count == ids.count,
                  ids.allSatisfy({ $0 == "main" || UUID(uuidString: $0) != nil }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return profiles
        }
        let folder = url.deletingLastPathComponent().appendingPathComponent("Profiles")
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            guard !names.contains(where: { UUID(uuidString: $0) != nil }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        } catch CocoaError.fileReadNoSuchFile { }
        return [PhoneProfile(id: "main", name: "Privacy Music")]
    }

    private init() {
        profiles = (try? Self.readProfiles(registry)) ?? []
        active = PhoneProfile.currentID
        library = MusicLibrary.shared
    }

    func saveName(_ input: String, id: String?) {
        let name = String(input.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        guard !name.isEmpty else { return }
        do {
            var updated = try Self.readProfiles(registry)
            guard updated.contains(where: { $0.id == active }) else { throw CocoaError(.fileReadCorruptFile) }
            if let id {
                guard let i = updated.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileReadCorruptFile) }
                updated[i].name = name
            } else {
                let profile = PhoneProfile(id: UUID().uuidString, name: name)
                try FileManager.default.createDirectory(at: PhoneProfile.directory(for: profile.id), withIntermediateDirectories: true)
                updated.append(profile)
            }
            try Storage.write(JSONEncoder().encode(updated), to: registry)
            profiles = updated
        } catch { self.error = error.localizedDescription }
    }

    func select(_ id: String, player: PlayerController) {
        guard id != active, profiles.contains(where: { $0.id == id }) else { return }
        let defaults = UserDefaults.standard
        player.leaveProfile()
        // Each profile keeps its own choice: the computer must never receive another profile's library.
        defaults.set(Link.shared.enabled, forKey: "link_on." + active)
        defaults.set(Link.shared.syncOn, forKey: "link_sync." + active)
        Link.shared.syncOn = false
        Link.shared.enabled = false
        defaults.set(defaults.bool(forKey: "phone.tasteComplete"), forKey: "tasteDone." + active)
        defaults.set(id, forKey: "phone.profile")
        defaults.set(defaults.bool(forKey: "tasteDone." + id), forKey: "phone.tasteComplete")
        MusicLibrary.shared = MusicLibrary(directory: PhoneProfile.currentDirectory)
        library = MusicLibrary.shared
        PlayLog.shared.version &+= 1 // another profile's log
        PhoneTaste.shared.reload()
        HomeFeed.shared.load(profile: id)
        active = id
        Link.shared.syncOn = defaults.object(forKey: "link_sync." + id) as? Bool ?? false
        Link.shared.enabled = defaults.bool(forKey: "link_on." + id)
        player.enterProfile()
    }

    // Explicit additive exchange. A removed item on one profile cannot delete another's library.
    static func transfer(from source: MusicLibrary, to target: MusicLibrary, likes: Bool, lists: Bool) throws {
        var liked = target.liked, times = target.likedAt, all = target.playlists, tombs = target.tombs
        if likes {
            var ids = Set(liked.map(\.id))
            for song in source.liked where ids.insert(song.id).inserted {
                liked.append(song)
                times[song.id] = MusicLibrary.now()
                tombs["like:" + song.id] = nil
            }
        }
        if lists {
            for list in source.playlists {
                if let i = all.firstIndex(where: { $0.id == list.id }) {
                    var ids = Set(all[i].songs.map(\.id))
                    let additions = list.songs.filter { ids.insert($0.id).inserted }
                    if !additions.isEmpty {
                        all[i].songs += additions
                        all[i].modified = MusicLibrary.now()
                    }
                } else {
                    all.append(list)
                    tombs["playlist:" + list.id] = nil
                }
            }
        }
        if liked != target.liked || all != target.playlists {
            try target.replaceAll(liked: liked, likedAt: times, playlists: all, tombs: tombs)
        }
    }
}
