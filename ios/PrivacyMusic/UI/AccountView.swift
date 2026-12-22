import SwiftUI
import PhotosUI
import ImageIO

/// The account page (J2/J2+): banner, photo, nick and bio, figures, favourites, habits and achievements.
struct AccountView: View {
    var palette = PhonePalette()
    @ObservedObject private var store = ProfileStore.shared
    @ObservedObject private var taste = PhoneTaste.shared
    @EnvironmentObject private var music: MusicLibrary
    @EnvironmentObject private var player: PlayerController
    @ScaledMetric(relativeTo: .title3) private var tileHeight: CGFloat = 88
    @State private var card = ProfileCard()
    @State private var banner: UIImage?
    @State private var revision = UUID()
    @State private var month: StatsView.Calc?
    @State private var all: StatsView.Calc?
    /// Plays per weekday (0 = Sunday) and hour.
    @State private var heat: [[Int]] = []
    @State private var since: Int64?
    @State private var editing = false
    @State private var sharing = false

    private var directory: URL { PhoneProfile.directory(for: store.active) }
    private var nick: String { card.nick ?? store.currentName }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                head
                identity.padding(.top, PD.gap)
                content.padding(.top, PD.section)
            }
            .padding(.bottom, PD.section)
        }
        .ignoresSafeArea(.container, edges: .top)
        .phoneHeroEdges()
        .toolbarBackground(.hidden, for: .navigationBar)
        .phoneSurface()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(store.active)|\(revision.uuidString)") { reload() }
        .task(id: "\(store.active)|\(music.plays.count)") { count() }
        .sheet(isPresented: $editing) {
            ProfileEditor(card: card) { revision = UUID() }.phoneSheet()
        }
        .sheet(isPresented: $sharing) {
            ProfileShareSheet(card: card, banner: banner, month: month).phoneSheet()
        }
    }

    private func reload() {
        card = ProfileCard.load(from: directory)
        banner = UIImage(contentsOfFile: ProfileCard.banner(in: directory).path)
    }

    private func count() {
        month = StatsView.calc(plays: music.plays, songs: music.songs, days: 30)
        all = StatsView.calc(plays: music.plays, songs: music.songs, days: 0)
        var table = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        let calendar = Calendar.current
        for play in music.plays {
            let date = Date(timeIntervalSince1970: Double(play.at) / 1000)
            table[calendar.component(.weekday, from: date) - 1][calendar.component(.hour, from: date)] += 1
        }
        heat = table
        since = (music.plays.map(\.at) + Array(music.likedAt.values)).filter { $0 > 0 }.min()
    }

    // MARK: header

    private var head: some View {
        ZStack(alignment: .bottomLeading) {
            bannerView
                .frame(maxWidth: .infinity)
                .frame(height: 216)
                .clipped()
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, palette.base], startPoint: .top, endPoint: .bottom).frame(height: 86)
                }
                .padding(.bottom, 48)
            HStack(alignment: .bottom, spacing: PD.tight) {
                ProfileAvatar(id: store.active, size: 96, revision: revision)
                    .overlay { Circle().strokeBorder(palette.base, lineWidth: 3) }
                Spacer(minLength: PD.tight)
                // Side by side when they fit, one over the other with enlarged text: never a cut label.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: PD.tight) { editButton; shareButton }
                    VStack(alignment: .trailing, spacing: PD.tight) { editButton; shareButton }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, PD.margin)
        }
    }

    private var editButton: some View {
        Button { editing = true } label: {
            Text(T("Редагувати")).font(.subheadline).lineLimit(1).fixedSize()
        }
        .buttonStyle(PMCapsule(prominent: false, small: true))
    }

    private var shareButton: some View {
        Button { sharing = true } label: {
            Text(T("Поділитися")).font(.subheadline).lineLimit(1).fixedSize()
        }
        .buttonStyle(PMCapsule(prominent: true, small: true))
    }

    @ViewBuilder private var bannerView: some View {
        if let banner {
            Image(uiImage: banner).resizable().scaledToFill()
        } else if let songs = month?.songs, songs.count >= 4 {
            let covers = songs.prefix(4).map { $0.0.thumbnail }
            VStack(spacing: 0) {
                HStack(spacing: 0) { cover(covers[0]); cover(covers[1]) }
                HStack(spacing: 0) { cover(covers[2]); cover(covers[3]) }
            }
            .blur(radius: 30)
        } else {
            LinearGradient(colors: [palette.tint.opacity(0.55), palette.base], startPoint: .top, endPoint: .bottom)
        }
    }

    private func cover(_ url: String?) -> some View {
        Color.clear.overlay { RemoteImage(url: YTParser.resize(url, 240), sharp: true) }.clipped()
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: nick).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(palette.nickColor(card.color))
            if let bio = card.bio {
                Text(verbatim: bio).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            Text(metaLine).font(.footnote).foregroundStyle(.secondary).padding(.top, 2)
        }
        .padding(.horizontal, PD.margin)
    }

    private var metaLine: String {
        var parts: [String] = []
        if let since {
            let date = Date(timeIntervalSince1970: Double(since) / 1000)
            // With the day, so that Ukrainian and Polish get the right case of the month.
            let text = date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: I18n.current)))
            parts.append(T("Слухаєте з {0}", text))
        }
        let hours = (all?.minutes ?? 0) / 60
        if hours > 0 { parts.append(T("{0} год музики", hours)) }
        return parts.joined(separator: " · ")
    }

    // MARK: content

    private var content: some View {
        VStack(alignment: .leading, spacing: PD.section) {
            if music.statsUnavailable {
                StatsUnavailableRow()
                    .padding(PD.gap + 4).frame(maxWidth: .infinity, alignment: .leading)
                    .background(PhoneCardFill(radius: PD.heroRadius))
            } else {
                tiles
                topArtists
                topSongs
                habits
                achievements
            }
            VStack(spacing: 0) {
                NavigationLink { ProfilesView().phoneBack() } label: { row(T("Профілі"), "person.2.fill") }
            }
            .buttonStyle(.plain)
            .background(PhoneCardFill(radius: PD.heroRadius))
            HStack(spacing: 0) {
                Text(T("Профіль зберігається лише на цьому iPhone")).font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, PD.margin)
    }

    private func row(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: PD.gap) {
            Image(systemName: symbol).foregroundStyle(palette.tint).frame(width: 28)
            Text(title)
            Spacer()
            Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
        }
        .padding(.horizontal, PD.gap + 4).frame(minHeight: PD.trackRow).contentShape(Rectangle())
    }

    private var tiles: some View {
        let empty = (month?.streams ?? 0) == 0
        let columns = [GridItem(.flexible(), spacing: PD.gap), GridItem(.flexible(), spacing: PD.gap)]
        return LazyVGrid(columns: columns, spacing: PD.gap) {
            tile(empty ? "—" : "\(month?.minutes ?? 0)", T("хвилин цього місяця"))
            tile(empty ? "—" : "\(month?.streams ?? 0)", T("Прослуховувань"))
            tile(empty ? "—" : "\(month?.streak ?? 0)", streakLabel(month?.streak ?? 0))
            tile(empty ? "—" : "\(month?.artists.count ?? 0)", T("Виконавці"))
        }
    }

    private func tile(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(PD.gap + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: tileHeight)
        .background(PhoneCardFill(radius: 18))
        .accessibilityElement(children: .combine)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
    }

    private var topArtists: some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            HStack {
                sectionTitle(T("Топ виконавців"))
                Spacer()
                NavigationLink { StatsView().phoneBack() } label: {
                    Text(T("Уся статистика")).font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint)
                        .frame(minHeight: PD.hit)
                }
            }
            if let artists = month?.artists, !artists.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: PD.gap) {
                        ForEach(artists.prefix(10), id: \.0) { artist in artistCircle(artist.0) }
                    }
                }
                .contentMargins(.horizontal, PD.margin, for: .scrollContent)
                .padding(.horizontal, -PD.margin)
            } else {
                Text(T("Поки немає даних")).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func artist(named name: String) -> TasteArtist {
        if let chosen = taste.artists.first(where: { $0.id == ArtistName.key(name) }) { return chosen }
        let credit = music.songs.values.flatMap { $0.artists }.first { $0.name == name && $0.id != nil }
        return TasteArtist(name: name, browseID: credit?.id).withSeedChannel
    }

    private func artistCircle(_ name: String) -> some View {
        let found = artist(named: name)
        return NavigationLink {
            BrowsePageView(browseId: found.browseID ?? "", expectedArtist: found).phoneSurface().phoneBack()
        } label: {
            VStack(spacing: PD.tight - 2) {
                TastePortrait(artist: found).frame(width: 84, height: 84)
                Text(verbatim: found.shownName).font(.subheadline.weight(.medium)).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center).allowsTightening(true).minimumScaleFactor(0.9)
            }
            .frame(width: 100)
        }
        .accessibilityLabel(name)
    }

    @ViewBuilder private var topSongs: some View {
        if let songs = month?.songs, !songs.isEmpty {
            VStack(alignment: .leading, spacing: PD.tight) {
                HStack {
                    sectionTitle(T("Топ пісень"))
                    Spacer()
                    Button { player.playAll(songs.prefix(20).map { $0.0 }) } label: {
                        Text(T("Відтворити все")).font(.subheadline.weight(.semibold)).foregroundStyle(palette.tint)
                            .frame(minHeight: PD.hit)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(songs.prefix(5).enumerated()), id: \.offset) { i, item in
                        Button { player.playSongs(songs.prefix(20).map { $0.0 }, startAt: i) } label: {
                            SongRow(song: item.0, showsLike: false).padding(.horizontal, PD.gap).frame(minHeight: PD.trackRow)
                        }
                    }
                }
                .padding(.vertical, PD.tight)
                .background(PhoneCardFill(radius: PD.heroRadius))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var habits: some View {
        let peak = heat.flatMap { $0 }.max() ?? 0
        if peak > 0 {
            VStack(alignment: .leading, spacing: PD.tight) {
                sectionTitle(T("Коли ви слухаєте"))
                VStack(spacing: 2) {
                    ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { day in
                        HStack(spacing: 2) {
                            Text(Self.weekdayName(day)).font(.caption2).foregroundStyle(.secondary)
                                .frame(width: 28, alignment: .leading)
                                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            ForEach(0..<24, id: \.self) { hour in
                                let share = Double(heat[day][hour]) / Double(peak)
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(heat[day][hour] == 0 ? Color.primary.opacity(0.08) : palette.tint.opacity(0.25 + 0.75 * share))
                                    .frame(maxWidth: .infinity).frame(height: 10)
                            }
                        }
                    }
                    HStack { Text("00"); Spacer(); Text("06"); Spacer(); Text("12"); Spacer(); Text("18"); Spacer(); Text("23") }
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        .padding(.leading, 30)
                }
                .padding(PD.gap)
                .background(PhoneCardFill(radius: PD.heroRadius))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(T("Коли ви слухаєте"))
            }
        }
    }

    static func weekdayName(_ day: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: I18n.current)
        let names = calendar.shortStandaloneWeekdaySymbols
        return names.indices.contains(day) ? names[day] : ""
    }

    private struct Achievement: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let earned: Bool
    }

    private var earned: [Achievement] {
        let streams = all?.streams ?? 0, hours = (all?.minutes ?? 0) / 60
        let streak = month?.streak ?? 0, artists = all?.artists.count ?? 0
        return [
            Achievement(id: "p100", symbol: "play.circle.fill", title: T("{0} прослуховувань", 100), earned: streams >= 100),
            Achievement(id: "p1000", symbol: "star.circle.fill", title: T("{0} прослуховувань", 1000), earned: streams >= 1000),
            Achievement(id: "h10", symbol: "clock.fill", title: T("{0} год музики", 10), earned: hours >= 10),
            Achievement(id: "h100", symbol: "hourglass.circle.fill", title: T("{0} год музики", 100), earned: hours >= 100),
            Achievement(id: "d7", symbol: "flame.fill", title: streakSentence(7), earned: streak >= 7),
            Achievement(id: "d30", symbol: "flame.circle.fill", title: streakSentence(30), earned: streak >= 30),
            Achievement(id: "a50", symbol: "music.mic", title: T("{0} виконавців", 50), earned: artists >= 50),
        ]
    }

    private func badgeTile(_ badge: Achievement) -> some View {
        VStack(spacing: 4) {
            Image(systemName: badge.symbol).font(.title2).foregroundStyle(palette.tint)
            Text(badge.title).font(.caption2).lineLimit(3)
        }
        .multilineTextAlignment(.center)
        .padding(PD.tight)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PhoneCardFill(radius: PD.heroRadius))
        .opacity(badge.earned ? 1 : 0.35)
        .accessibilityElement(children: .combine)
    }

    private var achievements: some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            sectionTitle(T("Досягнення"))
            // Two equal columns; a last odd one takes the whole row (F8.6).
            Grid(horizontalSpacing: PD.tight, verticalSpacing: PD.tight) {
                let all = earned
                ForEach(Array(stride(from: 0, to: all.count, by: 2)), id: \.self) { start in
                    GridRow {
                        if start + 1 < all.count {
                            badgeTile(all[start])
                            badgeTile(all[start + 1])
                        } else {
                            badgeTile(all[start]).gridCellColumns(2)
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension PhonePalette {
    /// Eight nick colours; one that would not read on this backdrop falls back to the text colour.
    static let nickChoices = ["tint", "amber", "terracotta", "ruby", "plum", "sapphire", "lagoon", "emerald"]

    func nickSwatch(_ id: String?) -> Color {
        guard let id, id != "tint", let accent = PhoneAccent.find(id) else { return tint }
        return Color(rgb: dark ? accent.dark : accent.light)
    }

    func nickReads(_ id: String) -> Bool { PhoneContrast.ratio(nickSwatch(id), base) >= 4.5 }

    func nickColor(_ id: String?) -> Color { nickReads(id ?? "tint") ? nickSwatch(id) : .primary }
}

/// Editing the profile: a live preview on top, then photo, banner, nick, bio and nick colour.
struct ProfileEditor: View {
    var palette = PhonePalette()
    @ObservedObject private var store = ProfileStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var card: ProfileCard
    @State private var nick: String
    @State private var bio: String
    @State private var avatarPick: PhotosPickerItem?
    @State private var bannerPick: PhotosPickerItem?
    @State private var banner: UIImage?
    @State private var revision = UUID()
    @State private var error: String?
    @State private var cropping: Crop?
    private let done: () -> Void

    private struct Crop: Identifiable {
        let id = UUID()
        let image: UIImage
        let avatar: Bool
    }

    init(card: ProfileCard, done: @escaping () -> Void) {
        _card = State(initialValue: card)
        _nick = State(initialValue: card.nick ?? "")
        _bio = State(initialValue: card.bio ?? "")
        self.done = done
    }

    private var directory: URL { PhoneProfile.directory(for: store.active) }
    private var avatarURL: URL { directory.appendingPathComponent("avatar.jpg") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: PD.gap) {
                    preview
                    pictureCard(T("Банер"), selection: $bannerPick, file: ProfileCard.banner(in: directory), avatar: false)
                    pictureCard(T("Фото"), selection: $avatarPick, file: avatarURL, avatar: true)
                    field(T("Нік"), text: $nick, limit: ProfileCard.nickLimit, lines: 1...1)
                    field(T("Біо"), text: $bio, limit: ProfileCard.bioLimit, lines: 2...3)
                    colours
                    if let error { Text(error).font(.footnote) }
                }
                .padding(PD.margin)
            }
            .background { PhoneBackdrop() }
            .navigationTitle(T("Редагувати профіль")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SheetCloseButton { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button(T("Готово"), action: save).fontWeight(.semibold) }
            }
        }
        .presentationDetents([.large])
        .onAppear { banner = UIImage(contentsOfFile: ProfileCard.banner(in: directory).path) }
        .task(id: avatarPick) { await load(avatarPick, avatar: true) }
        .task(id: bannerPick) { await load(bannerPick, avatar: false) }
        .fullScreenCover(item: $cropping) { crop in
            // The banner's shape on the profile: the screen's width by the banner's 216 pt.
            ImageCropSheet(image: crop.image, aspect: crop.avatar ? 1 : UIScreen.main.bounds.width / 216,
                           circle: crop.avatar, pixels: crop.avatar ? 600 : 1600) { picture in
                save(picture, to: crop.avatar ? avatarURL : ProfileCard.banner(in: directory))
            } overlay: {
                if !crop.avatar {
                    HStack(alignment: .bottom) {
                        ProfileAvatar(id: store.active, size: 96, revision: revision)
                        Spacer()
                    }
                    .padding(.horizontal, PD.margin)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .offset(y: 48)
                }
            }
        }
    }

    private var preview: some View {
        VStack(spacing: PD.tight) {
            ZStack(alignment: .bottom) {
                Group {
                    if let banner { Image(uiImage: banner).resizable().scaledToFill() }
                    else { LinearGradient(colors: [palette.tint.opacity(0.55), palette.base], startPoint: .top, endPoint: .bottom) }
                }
                .frame(maxWidth: .infinity).frame(height: 100)
                .clipShape(RoundedRectangle(cornerRadius: PD.cardRadius, style: .continuous))
                .padding(.bottom, 36)
                ProfileAvatar(id: store.active, size: 72, revision: revision)
                    .overlay { Circle().strokeBorder(palette.base, lineWidth: 3) }
            }
            Text(verbatim: nick.isEmpty ? store.currentName : nick).font(.title3.bold()).lineLimit(1)
                .foregroundStyle(palette.nickColor(card.color))
            Text(verbatim: bio).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
        }
    }

    /// The name on one line, the actions as round icons (F8.7).
    private func pictureCard(_ title: String, selection: Binding<PhotosPickerItem?>, file: URL,
                             avatar: Bool) -> some View {
        HStack(spacing: PD.tight) {
            Text(title).lineLimit(1)
            Spacer(minLength: PD.tight)
            PhotosPicker(selection: selection, matching: .images) { Image(systemName: "photo") }
                .buttonStyle(.pmIcon).accessibilityLabel(T("Вибрати"))
            if FileManager.default.fileExists(atPath: file.path) {
                Button {
                    if let image = UIImage(contentsOfFile: file.path) { cropping = Crop(image: image, avatar: avatar) }
                } label: { Image(systemName: "crop") }
                    .buttonStyle(.pmIcon).accessibilityLabel(T("Змінити кадр"))
                Button { remove(file) } label: { Image(systemName: "trash") }
                    .buttonStyle(.pmIcon).accessibilityLabel(T("Прибрати"))
            }
        }
        .padding(.horizontal, PD.gap + 4).frame(minHeight: PD.trackRow)
        .background(PhoneCardFill(radius: PD.heroRadius))
        .id(revision)
    }

    private func field(_ title: String, text: Binding<String>, limit: Int, lines: ClosedRange<Int>) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PD.tight) {
            TextField(title, text: text, axis: lines.upperBound > 1 ? .vertical : .horizontal)
                .lineLimit(lines)
                .onChange(of: text.wrappedValue) { _, value in
                    if value.count > limit { text.wrappedValue = String(value.prefix(limit)) }
                }
            Text(verbatim: "\(text.wrappedValue.count)/\(limit)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(PD.gap + 4).frame(minHeight: PD.trackRow)
        .background(PhoneCardFill(radius: PD.heroRadius))
    }

    private var colours: some View {
        VStack(alignment: .leading, spacing: PD.gap) {
            Text(T("Колір ніку"))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PD.gap), count: 4), spacing: PD.gap) {
                ForEach(PhonePalette.nickChoices, id: \.self) { id in
                    let selected = (card.color ?? "tint") == id
                    let reads = palette.nickReads(id)
                    Button { card.color = id } label: {
                        Circle().fill(palette.nickSwatch(id)).frame(width: 36, height: 36)
                            .padding(3)
                            .overlay {
                                if selected {
                                    Circle().strokeBorder(Color.primary, lineWidth: 2)
                                    Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(palette.base)
                                }
                            }
                            .opacity(reads ? 1 : 0.35)
                    }
                    .buttonStyle(.plain)
                    .disabled(!reads)
                    .accessibilityLabel(id == "tint" ? T("Як у темі") : PhoneAccent.find(id)?.name ?? id)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(PD.gap + 4).frame(maxWidth: .infinity, alignment: .leading)
        .background(PhoneCardFill(radius: PD.heroRadius))
    }

    private func save() {
        card.nick = nick
        card.bio = bio
        do {
            try card.save(to: directory)
            done()
            dismiss()
        } catch { self.error = error.userMessage }
    }

    private func remove(_ file: URL) {
        do {
            try FileManager.default.removeItem(at: file)
            banner = UIImage(contentsOfFile: ProfileCard.banner(in: directory).path)
            revision = UUID()
            done()
        } catch { self.error = error.userMessage }
    }

    /// Reads the picked photo, upright and small enough to move around, and opens the editor on it.
    private func load(_ pick: PhotosPickerItem?, avatar: Bool) async {
        guard let pick else { return }
        let profile = store.active
        do {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2400]
            guard let bytes = try await pick.loadTransferable(type: Data.self),
                  let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }
            guard !Task.isCancelled, profile == store.active else { return }
            cropping = Crop(image: UIImage(cgImage: thumb), avatar: avatar)
        } catch { if !Task.isCancelled { self.error = error.userMessage } }
        // So the same photo can be picked again.
        if avatar { avatarPick = nil } else { bannerPick = nil }
    }

    private func save(_ picture: UIImage, to url: URL) {
        do {
            guard let data = picture.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Storage.write(data, to: url)
            banner = UIImage(contentsOfFile: ProfileCard.banner(in: directory).path)
            revision = UUID()
            done()
        } catch { self.error = error.userMessage }
    }
}

/// The exact picture that will be shared, with switches for what goes on it.
struct ProfileShareSheet: View {
    var palette = PhonePalette()
    let card: ProfileCard
    let banner: UIImage?
    let month: StatsView.Calc?
    @ObservedObject private var store = ProfileStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var parts = ProfileShareCard.Parts()
    @State private var artistPicture: UIImage?
    @State private var songPicture: UIImage?
    @State private var image: Image?

    private var picture: ProfileShareCard {
        let directory = PhoneProfile.directory(for: store.active)
        return ProfileShareCard(name: card.nick ?? store.currentName, bio: card.bio,
                                nickColor: palette.nickColor(card.color), tint: palette.tint, base: palette.base,
                                card: palette.card, dark: palette.dark, banner: banner,
                                avatar: UIImage(contentsOfFile: directory.appendingPathComponent("avatar.jpg").path),
                                month: month, artistPicture: artistPicture, songPicture: songPicture, parts: parts)
    }

    private var hasStats: Bool { (month?.streams ?? 0) > 0 }
    private var partsKey: String { "\(parts.bio)\(parts.figures)\(parts.artist)\(parts.song)\(artistPicture != nil)\(songPicture != nil)" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: PD.gap) {
                    picture.clipShape(RoundedRectangle(cornerRadius: PD.cardRadius, style: .continuous))
                    VStack(spacing: 0) {
                        if card.bio != nil { toggle(T("Біо"), $parts.bio) }
                        if hasStats {
                            toggle(T("Статистика"), $parts.figures)
                            toggle(T("Топ виконавців"), $parts.artist)
                            toggle(T("Топ пісень"), $parts.song)
                        }
                    }
                    .background(PhoneCardFill(radius: PD.heroRadius))
                    if let image {
                        ShareLink(item: image, preview: SharePreview(card.nick ?? store.currentName, image: image)) {
                            Label(T("Поділитися"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                        }
                        .phoneAction(prominent: true)
                    }
                }
                .padding(PD.margin)
            }
            .background { PhoneBackdrop() }
            .navigationTitle(T("Поділитися профілем")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { SheetCloseButton { dismiss() } } }
        }
        .presentationDetents([.large])
        .task {
            if let song = month?.songs.first?.0 {
                songPicture = await loadImage(song.thumbnail)
                let name = month?.artists.first?.0
                let chosen = PhoneTaste.shared.artists.first { $0.name == name }?.thumbnail
                if let chosen { artistPicture = await loadImage(chosen) }
                else { artistPicture = songPicture }
            }
        }
        .task(id: partsKey) {
            let renderer = ImageRenderer(content: picture)
            renderer.scale = 3
            image = renderer.uiImage.map { Image(uiImage: $0) }
        }
    }

    private func loadImage(_ address: String?) async -> UIImage? {
        guard let url = YTParser.resize(address, 240), let file = await ImageCache.shared.load(url) else { return nil }
        return UIImage(contentsOfFile: file.path)
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: value).padding(.horizontal, PD.gap + 4).frame(minHeight: PD.trackRow)
    }
}
