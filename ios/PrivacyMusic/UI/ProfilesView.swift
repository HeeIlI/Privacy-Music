import SwiftUI
import ImageIO
import PhotosUI

struct ProfilesView: View {
    @ObservedObject private var store = ProfileStore.shared
    @EnvironmentObject private var player: PlayerController
    @EnvironmentObject private var music: MusicLibrary
    @State private var month: StatsView.Calc?
    @State private var week: StatsView.Calc?
    @State private var shareCard: Image?
    @State private var ringShown = false
    @EnvironmentObject private var downloads: Downloads
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var palette = PhonePalette()
    private struct NameTarget: Identifiable { let id = UUID(); let profile: String?; let name: String }
    @State private var naming: NameTarget?
    @State private var other: PhoneProfile?
    @State private var likes = true
    @State private var lists = true
    @State private var direction = 1
    @State private var done = false
    @State private var photo: PhotosPickerItem?
    @State private var revision = UUID()
    @State private var confirm = false

    private func avatarURL(_ id: String) -> URL {
        PhoneProfile.directory(for: id).appendingPathComponent("avatar.jpg")
    }

    private func avatar(_ id: String, size: CGFloat) -> some View {
        ProfileAvatar(id: id, size: size, revision: revision)
    }

    private func profileStat(_ title: String, _ value: String, _ symbol: String, pulse: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.subheadline).foregroundStyle(palette.tint)
                .symbolEffect(.pulse, isActive: pulse && !reduceMotion)
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity).padding(.vertical, 12).background(PhoneCardFill(radius: PD.heroRadius))
    }

    private func renderShareCard() {
        guard !music.statsUnavailable, let month, month.streams > 0 else { shareCard = nil; return }
        let avatar = UIImage(contentsOfFile: PhoneProfile.directory(for: store.active).appendingPathComponent("avatar.jpg").path)
        let renderer = ImageRenderer(content: ProfileShareCard(name: store.currentName, avatar: avatar, month: month))
        renderer.scale = 3
        shareCard = renderer.uiImage.map { Image(uiImage: $0) }
    }

    private var profileHeader: some View {
        let portrait = avatar(store.active, size: 108)
        return VStack(spacing: 12) {
            PhotosPicker(selection: $photo, matching: .images) {
                let days = week?.weekdays.filter { $0 > 0 }.count ?? 0
                ZStack {
                    Circle().stroke(palette.tint.opacity(0.15), lineWidth: 6)
                    Circle().trim(from: 0, to: ringShown ? CGFloat(days) / 7 : 0)
                        .stroke(AngularGradient(colors: [.orange, .pink, .purple, .orange], center: .center),
                                style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .spring(response: 0.9, dampingFraction: 0.85), value: ringShown)
                    portrait
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "camera.fill").padding(9).background(.regularMaterial, in: Circle())
                        }
                }
                .frame(width: 126, height: 126)
                .onAppear { ringShown = true }
            }.buttonStyle(.borderless).accessibilityLabel(T("Фото профілю"))
            Button { naming = NameTarget(profile: store.active, name: store.currentName) } label: {
                HStack(spacing: 6) {
                    Text(store.currentName).font(.title.bold()).multilineTextAlignment(.center)
                    Image(systemName: "pencil.circle.fill").font(.system(size: 24)).foregroundStyle(palette.tint)
                }
            }.buttonStyle(.borderless)
            HStack(spacing: PD.gap) {
                profileStat(T("Вподобані"), "\(music.liked.count)", "heart.fill")
                profileStat(T("Плейлисти"), "\(music.playlists.count)", "music.note.list")
                profileStat(T("Завантажено"), "\(downloads.songs.count)", "arrow.down.circle.fill")
            }
            if music.statsUnavailable {
                StatsUnavailableRow()
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(PhoneCardFill(radius: PD.heroRadius))
            }
            if !music.statsUnavailable, let month {
                HStack(spacing: PD.gap) {
                    profileStat(T("Цього місяця"), T("{0} хв", month.minutes), "clock.fill")
                    profileStat(T("Прослуховувань"), "\(month.streams)", "play.fill")
                    profileStat(T("Днів поспіль"), "\(month.streak)", "flame.fill", pulse: month.streak >= 3)
                }
                if let artist = month.artists.first {
                    NavigationLink { StatsView().phoneBack() } label: {
                        HStack(spacing: PD.gap) {
                            Image(systemName: "star.fill").foregroundStyle(palette.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(T("Топ виконавців")).font(.caption).foregroundStyle(.secondary)
                                Text(artist.0).font(.headline).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                        }.padding(14).background(PhoneCardFill(radius: PD.heroRadius))
                    }.buttonStyle(.plain)
                }
                if let top = month.songs.first {
                    Button { player.playSongs(month.songs.prefix(20).map { $0.0 }, startAt: 0) } label: {
                        HStack(spacing: PD.gap) {
                            CoverView(track: top.0.track, size: 56).clipShape(RoundedRectangle(cornerRadius: PD.rowArtRadius))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(T("Топ пісень")).font(.caption).foregroundStyle(.secondary)
                                Text(top.0.title).font(.headline).lineLimit(1)
                                if let artist = top.0.artists.first?.name {
                                    Text(artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            Spacer()
                            Image(systemName: "play.circle.fill").font(.title).foregroundStyle(palette.tint)
                        }.padding(14).background(PhoneCardFill(radius: PD.heroRadius))
                    }.buttonStyle(.plain)
                }
                if let week, week.minutes > 0 {
                    let peak = max(1, week.weekdays.max() ?? 1)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(T("Цього тижня")).font(.caption).foregroundStyle(.secondary)
                        HStack(alignment: .bottom, spacing: 6) {
                            ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { i in
                                Capsule().fill(palette.tint.opacity(week.weekdays[i] == peak ? 1 : 0.4))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 6 + 44 * CGFloat(week.weekdays[i]) / CGFloat(peak))
                            }
                        }
                        .frame(height: 50, alignment: .bottom)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(T("Цього тижня"))
                        .accessibilityValue(T("{0} хв", week.minutes))
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(PhoneCardFill(radius: PD.heroRadius))
                }
                if let shareCard {
                    ShareLink(item: shareCard, preview: SharePreview(store.currentName, image: shareCard)) {
                        Label(T("Поділитися підсумком"), systemImage: "square.and.arrow.up")
                    }.buttonStyle(.borderless)
                }
            }
            if FileManager.default.fileExists(atPath: avatarURL(store.active).path) {
                Button(T("Прибрати фото"), role: .destructive) {
                    do { try FileManager.default.removeItem(at: avatarURL(store.active)); revision = UUID() }
                    catch { store.error = error.userMessage }
                }.buttonStyle(.borderless).font(.footnote)
            }
        }
        .padding(.vertical, 20).padding(.horizontal, 4)
        .background { ProfileHeroBackground(tint: palette.tint) }
        .frame(maxWidth: .infinity)
        .task(id: music.plays.count) {
            month = StatsView.calc(plays: music.plays, songs: music.songs, days: 30)
            week = StatsView.calc(plays: music.plays, songs: music.songs, days: 7)
        }
        .task(id: "\(music.plays.count)|\(store.currentName)|\(revision)") {
            if month == nil { month = StatsView.calc(plays: music.plays, songs: music.songs, days: 30) }
            renderShareCard()
        }
        .task(id: photo) {
            guard let photo else { return }
            let profile = store.active
            defer { if self.photo == photo { self.photo = nil } }
            do {
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 640]
                guard let bytes = try await photo.loadTransferable(type: Data.self),
                      let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                      let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                      let data = UIImage(cgImage: thumb).jpegData(compressionQuality: 0.85)
                else { throw CocoaError(.fileReadCorruptFile) }
                guard !Task.isCancelled, profile == store.active else { return }
                try Storage.write(data, to: avatarURL(profile))
                revision = UUID()
            } catch { if !Task.isCancelled { store.error = error.userMessage } }
        }
    }

    var body: some View {
        Form {
            profileHeader.listRowBackground(Color.clear)
            Section {
                ForEach(store.profiles) { profile in
                    HStack {
                        Button { store.select(profile.id, player: player) } label: {
                            HStack {
                                avatar(profile.id, size: 40)
                                Text(profile.name).foregroundStyle(.primary)
                                Spacer()
                                if profile.id == store.active { Image(systemName: "checkmark") }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.borderless)
                        Button { naming = NameTarget(profile: profile.id, name: profile.name) } label: {
                            Image(systemName: "pencil").frame(width: 44, height: 44)
                        }.buttonStyle(.borderless).accessibilityLabel(T("Перейменувати"))
                    }
                }
                Button { naming = NameTarget(profile: nil, name: "") } label: {
                    Label(T("Новий профіль"), systemImage: "person.badge.plus")
                }
            } footer: { Text(T("Файли й завантаження спільні. Історія окрема.")) }.phoneRows()
            if store.profiles.count > 1 {
                Section {
                    Picker(T("Профілі"), selection: $other) {
                        Text(T("Вибрати")).tag(Optional<PhoneProfile>.none)
                        ForEach(store.profiles.filter { $0.id != store.active }) { profile in
                            Text(profile.name).tag(Optional(profile))
                        }
                    }
                    Toggle(T("Вподобані"), isOn: $likes)
                    Toggle(T("Плейлисти"), isOn: $lists)
                    if let other {
                        Picker(T("Синхронізація"), selection: $direction) {
                            Text(store.currentName + " → " + other.name).tag(0)
                            Text(T("В обидва боки")).tag(1)
                            Text(other.name + " → " + store.currentName).tag(2)
                        }
                        Button { confirm = true } label: {
                            Label(T("Синхронізувати зараз"), systemImage: "arrow.triangle.2.circlepath")
                        }.disabled(!likes && !lists)
                    }
                } header: {
                    Text("Обмін між профілями на цьому пристрої")
                } footer: {
                    Text("Лише вибрані пісні й плейлисти доповнять інший профіль. Видалення, фото й історія не переносяться.")
                }.phoneRows()
            }
        }
        .onChange(of: store.active) { _, _ in other = nil; photo = nil; confirm = false }
        .confirmationDialog("Додати відсутні пісні?", isPresented: $confirm, titleVisibility: .visible) {
            if let other, other.id != store.active {
                Button(T("Синхронізувати зараз")) { exchange(other) }
            }
        } message: {
            if let other {
                Text(direction == 0 ? store.currentName + " → " + other.name :
                    direction == 2 ? other.name + " → " + store.currentName : store.currentName + " ↔ " + other.name)
            }
        }
        .phoneSurface()
        .navigationTitle(T("Профілі"))
        .sheet(item: $naming) { target in
            NameSheet(title: "Нікнейм", confirm: T("Зберегти"), initial: target.name, placeholder: "Нікнейм", limit: 40) { name, _ in
                store.saveName(name, id: target.profile)
                other = nil
            }.phoneSheet()
        }
        .phoneToast(Binding(get: { done ? T("Готово") : nil }, set: { if $0 == nil { done = false } }), symbol: "checkmark.circle")
        .alert("Помилка профілю", isPresented: Binding(get: { store.error != nil }, set: { _ in store.error = nil })) {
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
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Circle().fill(LinearGradient(colors: [.orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.fill").font(.system(size: size * 0.5)).foregroundStyle(.white)
                }
            }
            .clipShape(Circle()).accessibilityHidden(true)
            .task(id: "\(id)|\(revision?.uuidString ?? "")|\(Int(size))") {
                let url = PhoneProfile.directory(for: id).appendingPathComponent("avatar.jpg")
                guard let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else {
                    image = nil; return
                }
                let side = CoverMemory.pixels(size, scale: scale)
                image = await CoverMemory.picture("avatar:\(id):\(date.timeIntervalSince1970):\(side)", local: url, side: side)
            }
    }
}

/// A picture of this month in music. Made on the phone; it leaves only through the share sheet the person opens.
struct ProfileShareCard: View {
    let name: String
    let avatar: UIImage?
    let month: StatsView.Calc

    private func figure(_ value: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.bold().monospacedDigit())
            Text(title).font(.caption)
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            // Not ProfileAvatar: ImageRenderer draws once and does not wait for its async loading.
            Circle().fill(.white.opacity(0.25)).frame(width: 96, height: 96)
                .overlay {
                    if let avatar { Image(uiImage: avatar).resizable().scaledToFill() }
                    else { Image(systemName: "person.fill").font(.system(size: 44)) }
                }
                .clipShape(Circle())
            Text(name).font(.title.bold())
            HStack(spacing: 20) {
                figure(T("{0} хв", month.minutes), T("Цього місяця"))
                figure("\(month.streams)", T("Прослуховувань"))
                figure("\(month.streak)", T("Днів поспіль"))
            }
            if let artist = month.artists.first {
                VStack(spacing: 2) { Text(T("Топ виконавців")).font(.caption); Text(artist.0).font(.headline) }
            }
            if let song = month.songs.first {
                VStack(spacing: 2) { Text(T("Топ пісень")).font(.caption); Text(song.0.title).font(.headline) }
            }
            Text(verbatim: "Privacy Music").font(.footnote.bold()).opacity(0.75)
        }
        .foregroundStyle(.white).multilineTextAlignment(.center).lineLimit(2)
        .padding(28).frame(width: 360)
        .background(LinearGradient(colors: [.orange, .pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

/// The profile header's backdrop: a still mesh of the theme colour (iOS 18), a gradient before that. Never animated.
private struct ProfileHeroBackground: View {
    let tint: Color
    var body: some View {
        Group {
            if #available(iOS 18.0, *) {
                MeshGradient(width: 3, height: 3, points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.55, 0.45], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1]
                ], colors: [
                    tint.opacity(0.55), .pink.opacity(0.35), .purple.opacity(0.4),
                    .orange.opacity(0.3), tint.opacity(0.25), .indigo.opacity(0.3),
                    .clear, .clear, .clear
                ])
            } else {
                LinearGradient(colors: [tint.opacity(0.5), .pink.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: PD.cardRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}
