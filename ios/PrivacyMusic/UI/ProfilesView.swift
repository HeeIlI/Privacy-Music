import SwiftUI

struct ProfilesView: View {
    @ObservedObject private var store = ProfileStore.shared
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed
    @EnvironmentObject private var music: MusicLibrary
    var palette = PhonePalette()
    private struct NameTarget: Identifiable { let id = UUID(); let profile: String?; let name: String }
    @State private var naming: NameTarget?
    @State private var other: PhoneProfile?
    @State private var likes = true
    @State private var lists = true
    @State private var direction = 1
    @State private var done = false
    @State private var confirm = false

    var body: some View {
        PhonePage(title: T("Профілі")) {
            PhoneCard {
                ForEach(store.profiles) { profile in
                    Button { store.select(profile.id, player: player) } label: {
                        HStack(spacing: PD.gap) {
                            ProfileAvatar(id: profile.id, size: 40)
                            Text(profile.name).foregroundStyle(.primary).lineLimit(1)
                            Spacer(minLength: PD.tight)
                            Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(palette.tint)
                                .opacity(profile.id == store.active ? 1 : 0)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 60).contentShape(Rectangle())
                    }
                    .buttonStyle(PhoneRowStyle())
                    .accessibilityAddTraits(profile.id == store.active ? .isSelected : [])
                    .contextMenu {
                        Button { naming = NameTarget(profile: profile.id, name: profile.name) } label: {
                            Label(T("Перейменувати"), systemImage: "pencil")
                        }
                    }
                    PhoneDivider(icon: true)
                }
                Button { naming = NameTarget(profile: nil, name: "") } label: {
                    HStack(spacing: PD.gap) {
                        Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(palette.tint)
                            .frame(width: 40, height: 40).background(palette.tint.opacity(0.16), in: Circle())
                        Text(T("Новий профіль")).foregroundStyle(.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16).frame(minHeight: 60).contentShape(Rectangle())
                }
                .buttonStyle(PhoneRowStyle())
            }
            if store.profiles.count > 1 {
                PhoneCard(title: T("Обмін між профілями на цьому пристрої")) {
                    PhoneChoiceLine(title: T("Профілі"), selection: $other,
                                    options: [PhoneOption(Optional<PhoneProfile>.none, T("Вибрати"))]
                                        + store.profiles.filter { $0.id != store.active }.map { PhoneOption(Optional($0), $0.name) })
                    PhoneDivider()
                    PhoneToggleRow(title: T("Вподобані"), isOn: $likes)
                    PhoneDivider()
                    PhoneToggleRow(title: T("Плейлисти"), isOn: $lists)
                    if let other {
                        PhoneDivider()
                        PhoneChoiceLine(title: T("Синхронізація"), selection: $direction,
                                        options: [PhoneOption(0, store.currentName + " → " + other.name),
                                                  PhoneOption(1, T("В обидва боки")),
                                                  PhoneOption(2, other.name + " → " + store.currentName)])
                        PhoneDivider()
                        PhoneButtonRow(title: T("Синхронізувати зараз"), symbol: "arrow.triangle.2.circlepath") { confirm = true }
                            .disabled(!likes && !lists)
                    }
                }
            }
        }
        .onChange(of: store.active) { _, _ in other = nil; confirm = false }
        .confirmationDialog(T("Додати відсутні пісні?"), isPresented: $confirm, titleVisibility: .visible) {
            if let other, other.id != store.active {
                Button(T("Синхронізувати зараз")) { exchange(other) }
            }
        } message: {
            if let other {
                Text(direction == 0 ? store.currentName + " → " + other.name :
                    direction == 2 ? other.name + " → " + store.currentName : store.currentName + " ↔ " + other.name)
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                InfoTip(title: T("Профілі"),
                        text: T("Файли й завантаження спільні. Історія окрема.") + " "
                            + T("Лише вибрані пісні й плейлисти доповнять інший профіль. Видалення, фото й історія не переносяться."))
            }
        }
        .sheet(item: $naming) { target in
            NameSheet(title: T("Нікнейм"), confirm: T("Зберегти"), initial: target.name, placeholder: T("Нікнейм"), limit: 40) { name, _ in
                store.saveName(name, id: target.profile)
                other = nil
            }.phoneSheet()
        }
        .phoneToast(Binding(get: { done ? T("Готово") : nil }, set: { if $0 == nil { done = false } }), symbol: "checkmark.circle")
        .alert(T("Помилка профілю"), isPresented: Binding(get: { store.error != nil }, set: { _ in store.error = nil })) {
            Button(T("Закрити")) {}
        } message: { Text(store.error ?? "") }
    }

    private func exchange(_ profile: PhoneProfile) {
        let peer = MusicLibrary(directory: PhoneProfile.directory(for: profile.id))
        guard !peer.statsUnavailable, !store.library.statsUnavailable else {
            store.error = T("Дані недоступні"); return
        }
        do {
            if direction != 2 { try ProfileStore.transfer(from: store.library, to: peer, likes: likes, lists: lists) }
            if direction != 0 { try ProfileStore.transfer(from: peer, to: store.library, likes: likes, lists: lists) }
            done = true
        } catch { store.error = error.userMessage }
    }
}

/// The profile picture, or a placeholder. Shared by Profiles and Settings.
struct ProfileAvatar: View {
    let id: String
    let size: CGFloat
    var revision: UUID? = nil
    @State private var photo: (owner: String, image: UIImage)?
    /// A new or removed photo reaches every avatar on screen, the one in Home's bar too.
    static let changed = Notification.Name("profile.avatar.changed")
    @State private var edits = 0
    @Environment(\.displayScale) private var scale

    var body: some View {
        Circle().fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                if let image = photo?.owner == id ? photo?.image : nil {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.fill").font(.system(size: size * 0.5)).foregroundStyle(.white)
                }
            }
            .clipShape(Circle()).accessibilityHidden(true)
            .onReceive(NotificationCenter.default.publisher(for: Self.changed)) { _ in edits += 1 }
            .task(id: "\(id)|\(revision?.uuidString ?? "")|\(edits)|\(Int(size))") {
                let owner = id
                let url = PhoneProfile.directory(for: owner).appendingPathComponent("avatar.jpg")
                let date = await Task.detached(priority: .userInitiated) {
                    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
                }.value
                guard !Task.isCancelled else { return }
                guard let date else { photo = nil; return }
                let side = CoverMemory.pixels(size, scale: scale)
                let image = await CoverMemory.picture("avatar:\(owner):\(date.timeIntervalSince1970):\(side)", local: url, side: side)
                guard !Task.isCancelled else { return }
                photo = image.map { (owner, $0) }
            }
    }
}
