import SwiftUI

/// «Новинки ваших виконавців»: only with statistics on, since it is made from them.
struct ReleasesSection: View {
    @ObservedObject private var sections = SearchSections.shared
    @EnvironmentObject private var music: MusicLibrary

    private var available: Bool { music.statsOn && !music.statsUnavailable }

    var body: some View {
        VStack(alignment: .leading, spacing: PD.gap) {
            if available && !sections.releases.isEmpty {
                HStack(spacing: PD.tight) {
                    Text(T("Новинки ваших виконавців")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    InfoTip(title: T("Новинки ваших виконавців"),
                            text: T("Щоб знайти новинки, застосунок відкриває сторінки ваших виконавців на YouTube. Акаунт не потрібен."))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(sections.releases) { item in
                            ItemLink(item: item) { ItemCard(item: item) }
                        }
                    }
                }
                .scrollClipDisabled()
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task {
            guard available else { return }
            let plays = music.plays, songs = music.songs
            let channels = await Task.detached(priority: .userInitiated) {
                SearchSections.topChannels(plays: plays, songs: songs)
            }.value
            Diag.mark("calc.search")
            await sections.loadReleases(channels: channels)
        }
    }
}

/// «Під настрій і заняття».
struct MoodsSection: View {
    /// The space under the releases when both are shown: the same as between any two sections of the page.
    let spacing: CGFloat
    @ObservedObject private var sections = SearchSections.shared

    var body: some View {
        VStack(alignment: .leading, spacing: PD.gap) {
            if !sections.moods.isEmpty {
                Text(T("Під настрій і заняття")).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal, showsIndicators: false) {
                    // Not a grid: its two rows shared column widths, and the chips stood scattered (IMG_1021).
                    VStack(alignment: .leading, spacing: PD.tight) {
                        ForEach(MoodLink.rows(sections.moods), id: \.first?.id) { row in
                            HStack(spacing: PD.tight) {
                                ForEach(row) { mood in
                                    NavigationLink {
                                        MoodPageView(link: mood).phoneSurface().phoneBack()
                                    } label: { Text(mood.shownTitle).font(.subheadline).lineLimit(1) }
                                    .buttonStyle(.pmSecondary)
                                    .fixedSize()
                                }
                            }
                        }
                    }
                }
                .scrollClipDisabled()
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .padding(.top, sections.releases.isEmpty || sections.moods.isEmpty ? 0 : spacing)
        .task { await sections.loadMoods() }
    }
}

/// «Чарт · region»: the catalogue region already goes with every request.
struct ChartSection: View {
    @ObservedObject private var sections = SearchSections.shared
    private var player: PlayerController { PlayerController.shared! } // no state read here: not observed

    private var title: String {
        let region = YTMusic.region
        let name = Locale(identifier: I18n.current).localizedString(forRegionCode: region) ?? region
        return T("Чарт") + " · " + name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PD.gap) {
            if !sections.chart.isEmpty {
                HStack(spacing: PD.tight) {
                    Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    NavigationLink {
                        BrowsePageView(browseId: "FEmusic_charts").phoneSurface().phoneBack()
                    } label: { Text(T("Увесь чарт")).font(.subheadline) }
                    .buttonStyle(.pmText)
                }
                let songs = sections.chart.compactMap(\.song)
                if songs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(sections.chart) { item in
                                ItemLink(item: item) { ItemCard(item: item) }
                            }
                        }
                    }
                    .scrollClipDisabled()
                } else {
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                        Button { player.playSongs(songs, startAt: index) } label: {
                            SongRow(song: song, index: index)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .task { await sections.loadChart() }
    }
}

/// The playlists of one mood.
struct MoodPageView: View {
    let link: MoodLink
    @State private var shelves: [Shelf] = []
    @State private var error: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: PD.section) {
                ForEach(shelves) { ShelfView(shelf: $0) }
            }
            .padding(.vertical)
        }
        .overlay {
            if shelves.isEmpty {
                if let error { LoadError(message: error) { Task { await load() } } }
                else { PhoneLoading(rows: 6) }
            }
        }
        .navigationTitle(link.shownTitle).phonePageTitle()
        .task { if shelves.isEmpty { await load() } }
    }

    private func load() async {
        error = nil
        do {
            let page = try await YTMusic.shared.browse(link.browseId, params: link.params)
            shelves = page.shelves
            if shelves.isEmpty { error = T("Нічого не вдалося знайти") }
        } catch {
            if !Task.isCancelled { self.error = error.userMessage }
        }
    }
}
