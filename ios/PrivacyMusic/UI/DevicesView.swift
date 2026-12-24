import SwiftUI

/// Settings → Devices nearby: scan the computer's code (or connect by its address and compare digits), choose what
/// syncs and which way, move the music between the iPhone and the computer, keep a backup there.
struct DevicesView: View {
    @EnvironmentObject private var link: Link
    @EnvironmentObject private var player: PlayerController
    @State private var address = ""
    @State private var searching = false
    @State private var found: [String] = []
    @State private var nothingFound = false
    @State private var search: Task<Void, Never>?
    @State private var scanning = false
    @State private var fetching = false
    @State private var fetchedBackup: URL?
    @State private var noBackup = false
    @EnvironmentObject private var music: MusicLibrary
    /// The one "Sync" screen of Settings also holds the backup copies.
    var backups = false
    var palette = PhonePalette()

    var body: some View {
        PhonePage(title: backups ? T("Синхронізація") : T("Пристрої поруч")) {
            PhoneCard {
                PhoneRow(T("Комп'ютер"), glyph: .devices) {
                    Toggle(T("Комп'ютер"), isOn: $link.enabled).labelsHidden().tint(palette.switchTint)
                        .disabled(PhonePolicy.offline)
                }
            }
            if !link.enabled {
                introSections
            } else {
                statusSection
                if let peer = link.peers.first {
                    PhoneCard { LinkHero(peer: peer).padding(.horizontal, 16) }
                    PhoneCard(title: T("Комп'ютер")) {
                        PhoneRow(peer.name, value: peer.host)
                        PhoneDivider()
                        if link.status == .connected {
                            if player.current != nil {
                                PhoneButtonRow(title: T("Грати на комп'ютері"), symbol: "laptopcomputer") { link.playOnComputer() }
                                PhoneDivider(icon: true)
                            }
                            if link.remotePlaying {
                                PhoneButtonRow(title: T("Слухати тут"), symbol: "iphone") { link.listenHere() }
                                PhoneDivider(icon: true)
                            }
                        } else {
                            PhoneButtonRow(title: T("З'єднатися"), symbol: "link") { link.connect() }
                            PhoneDivider(icon: true)
                        }
                        PhoneButtonRow(title: T("Забути"), symbol: "xmark") { link.forget() }
                    }
                    if link.status == .connected { backupSection }
                }
                findSection
                PhoneCard {
                    PhoneRow(T("Синхронізація"), symbol: "arrow.triangle.2.circlepath") {
                        InfoTip(title: T("Синхронізація"), text: T("Вибір однаковий на обох пристроях: змінили тут — зміниться й на комп'ютері. Файли, що є лише на телефоні, не передаються."))
                        Toggle(T("Синхронізація"), isOn: $link.syncOn).labelsHidden().tint(palette.switchTint)
                    }
                    if link.syncOn {
                        ForEach(rows.indices, id: \.self) { i in
                            PhoneDivider()
                            DirectionRow(cat: rows[i].0, title: rows[i].1, icon: rows[i].2)
                                .padding(.horizontal, 16).padding(.vertical, PD.tight)
                        }
                        VStack(spacing: PD.tight) {
                            Button { link.syncNow() } label: {
                                Text(T("Синхронізувати")).font(.headline).frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.pmPrimary)
                            .disabled(link.status != .connected)
                            if let d = link.lastSync {
                                Text(T("Останній обмін: {0}", d.formatted(date: .omitted, time: .shortened)))
                                    .font(.footnote).foregroundStyle(palette.secondaryText)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            if backups { BackupSections() }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                InfoTip(title: T("Пристрої поруч"), text: T("Зв'язок із вашим комп'ютером у тій самій мережі Wi‑Fi, із наскрізним шифруванням. Жодних серверів."), privacy: T("Нічого не йде в інтернет."))
            }
        }
        .onDisappear { search?.cancel(); search = nil; searching = false }
        .sheet(isPresented: $scanning) { QRScannerView { link.pair(qr: $0) }.phoneSheet() }
        .navigationDestination(item: $fetchedBackup) { BackupImportView(initialFile: $0).phoneBack() }
        .alert(T("На комп'ютері ще немає вашої копії"), isPresented: $noBackup) { Button(T("Готово")) {} }
    }

    /// While the link is off: what it gives, and the two ways to start.
    @ViewBuilder private var introSections: some View {
        PhoneCard {
            PhoneRow(T("Грати на комп'ютері"), symbol: "laptopcomputer")
            PhoneDivider(icon: true)
            PhoneRow(T("Слухати тут"), symbol: "iphone")
            PhoneDivider(icon: true)
            PhoneRow(T("Синхронізація"), symbol: "arrow.triangle.2.circlepath")
        }
        note(T("Зв'язок із вашим комп'ютером у тій самій мережі Wi‑Fi, із наскрізним шифруванням. Жодних серверів."))
        PhoneCard {
            PhoneButtonRow(title: T("Увімкнути"), symbol: "power") { link.enabled = true }
            PhoneDivider(icon: true)
            scanButton
        }
        .disabled(PhonePolicy.offline)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.top, -14) // optical: the note belongs to the card above it
    }

    private var scanButton: some View {
        PhoneButtonRow(title: T("Сканувати QR"), symbol: "qrcode.viewfinder") { scanning = true }
            .disabled(PhonePolicy.offline)
    }

    private var backupSection: some View {
        PhoneCard {
            NavigationLink { BackupExportView(encrypted: true, toComputer: true).phoneBack() } label: {
                PhoneRow(T("Зберегти копію на ПК"), symbol: "laptopcomputer.and.arrow.down", chevron: true)
            }
            .buttonStyle(PhoneRowStyle())
            .disabled(music.liked.isEmpty && music.playlists.isEmpty)
            PhoneDivider(icon: true)
            PhoneButtonRow(title: T("Відновити з ПК"), symbol: "arrow.down.doc", busy: fetching) { restoreFromComputer() }
                .disabled(fetching)
        }
    }

    /// The file is read by the usual restore screen: key, preview, then "add".
    private func restoreFromComputer() {
        fetching = true
        Task {
            defer { fetching = false }
            guard let data = await link.fetchFromComputer() else { noBackup = true; return }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("from-computer.pmbackup")
            do { try data.write(to: file, options: .atomic); fetchedBackup = file } catch { noBackup = true }
        }
    }

    @ViewBuilder private var findSection: some View {
        PhoneCard {
            scanButton
            PhoneDivider(icon: true)
            PhoneButtonRow(title: T("Знайти комп'ютер"), symbol: "magnifyingglass", busy: searching) { find() }
                .disabled(searching || PhonePolicy.offline)
            if found.count > 1 {
                ForEach(found, id: \.self) { host in
                    PhoneDivider(icon: true)
                    PhoneButtonRow(title: host, symbol: "laptopcomputer") { link.open(host: host) }
                }
            }
            if nothingFound {
                PhoneDivider()
                PhoneRow(T("Не знайдено"))
            }
            PhoneDivider()
            DisclosureGroup(T("Ввести адресу")) {
                VStack(alignment: .leading, spacing: PD.gap) {
                    TextField(T("Адреса комп'ютера, напр. 192.168.1.20"), text: $address)
                        .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .frame(minHeight: PD.hit)
                    Button(link.peers.isEmpty ? T("Під'єднати комп'ютер") : T("Під'єднати інший комп'ютер")) { link.pair(host: address) }
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                        .frame(minHeight: PD.hit)
                }
            }
            .tint(palette.tint)
            .padding(.horizontal, 16).frame(minHeight: 52)
        }
        note(T("На комп'ютері в Privacy Music натисніть кнопку пристроїв біля гучності й увімкніть «Пристрої поруч» — там буде QR-код і адреса. iPhone попросить дозволу на доступ до локальної мережі."))
    }

    private func find() {
        searching = true
        nothingFound = false
        found = []
        search = Task {
            let hosts = await link.discover()
            guard !Task.isCancelled else { return }
            searching = false
            found = hosts
            nothingFound = hosts.isEmpty
            if hosts.count == 1, link.status != .connected { link.open(host: hosts[0]) }
        }
    }

    private var rows: [(String, String, String)] {
        [("likes", T("Вподобані пісні"), "hand.thumbsup"), ("playlists", T("Плейлисти"), "music.note.list"),
         ("eq", T("Пресети еквалайзера"), "slider.vertical.3")]
    }

    @ViewBuilder private var statusSection: some View {
        switch link.status {
        case .pairing(let code):
            PhoneCard(title: T("Перевірте код")) {
                VStack(spacing: PD.gap) {
                    Text(T("Перевірте, що на комп'ютері показано той самий код:"))
                    Text(verbatim: String(code.prefix(3)) + " " + String(code.suffix(3))).font(.system(size: 40, weight: .heavy, design: .rounded))
                    Text(T("Якщо коди відрізняються, хтось у мережі намагається втрутитися — скасуйте.")).font(.footnote).foregroundStyle(palette.secondaryText)
                    Button(T("Код збігається")) { link.confirmPairing(true) }.buttonStyle(.pmPrimary)
                    Button(T("Скасувати"), role: .cancel) { link.confirmPairing(false) }.frame(minHeight: PD.hit)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(16)
            }
        case .connecting:
            PhoneCard { PhoneRow(T("З'єднання…")) { ProgressView() } }
        case .connected:
            PhoneCard {
                PhoneRow(T("З'єднано")) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                }
            }
        case .failed(let msg):
            PhoneCard { PhoneRow(msg) }
        case .off:
            EmptyView()
        }
    }
}

/// One kind of data with four choices drawn as icons: iPhone → computer, both ways, computer → iPhone, off.
private struct DirectionRow: View {
    let cat: String
    let title: String
    let icon: String
    @State private var dir = "both"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
            Picker("", selection: $dir) {
                Image(systemName: "iphone").tag("to_pc").accessibilityLabel(T("Телефон → комп'ютер"))
                Image(systemName: "arrow.left.arrow.right").tag("both").accessibilityLabel(T("В обидва боки"))
                Image(systemName: "laptopcomputer").tag("to_phone").accessibilityLabel(T("Комп'ютер → телефон"))
                Image(systemName: "nosign").tag("off").accessibilityLabel(T("Не синхронізувати"))
            }
            .pickerStyle(.segmented)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { dir = SyncDirsIOS.get()[cat] ?? "both" }
        .onChange(of: dir) { _, d in
            guard d != SyncDirsIOS.get()[cat] else { return }
            SyncDirsIOS.set(cat, d)
            Link.shared.syncNow()
        }
    }

    private var label: String {
        switch dir {
        case "to_pc": return T("Телефон → комп'ютер")
        case "to_phone": return T("Комп'ютер → телефон")
        case "off": return T("Не синхронізується")
        default: return T("В обидва боки")
        }
    }
}

/// The link at a glance: iPhone ⟷ computer, its state, the last exchange, what is shared and what plays there.
private struct LinkHero: View {
    @EnvironmentObject private var link: Link
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let peer: Link.Peer

    private var color: Color {
        switch link.status {
        case .connected: return .green
        case .connecting, .pairing: return .orange
        default: return .secondary
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "iphone").font(.system(size: 34))
                Capsule().fill(color.gradient).frame(height: 4)
                    .overlay { ProgressView().controlSize(.small).phoneReveal(link.status == .connecting) }
                Image(systemName: "laptopcomputer").font(.system(size: 34))
                    .symbolEffect(.pulse, isActive: link.remotePlaying && !reduceMotion)
            }
            .accessibilityHidden(true)
            Text(peer.name).font(.headline)
            if let d = link.lastSync {
                Text(T("Останній обмін: {0}", d.formatted(date: .omitted, time: .shortened)))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if link.syncOn {
                HStack(spacing: 16) {
                    Label("\(music.liked.count)", systemImage: "heart.fill")
                    Label("\(music.playlists.count)", systemImage: "music.note.list")
                    Label("\(Equalizer.shared.state.presets.count)", systemImage: "slider.vertical.3")
                }
                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
            if let song = link.remoteSong {
                HStack(spacing: 10) {
                    CoverView(track: song.track, size: 44).clipShape(RoundedRectangle(cornerRadius: PD.rowArtRadius))
                    Text(T("Грає: {0}", song.title)).font(.footnote).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: link.status)
    }
}
