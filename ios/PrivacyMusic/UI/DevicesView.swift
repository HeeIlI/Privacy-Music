import SwiftUI

/// Settings → Devices nearby: connect to the computer by its address, compare the code, choose what syncs and which way,
/// move the music between the iPhone and the computer.
struct DevicesView: View {
    @EnvironmentObject private var link: Link
    @EnvironmentObject private var player: PlayerController
    @State private var address = ""

    var body: some View {
        Form {
            Section {
                Toggle(T("Пристрої поруч"), isOn: $link.enabled)
            } footer: {
                Text(T("Зв'язок із вашим комп'ютером у тій самій мережі Wi‑Fi, із наскрізним шифруванням. Жодних серверів."))
            }.phoneRows()
            if link.enabled {
                statusSection
                if let peer = link.peers.first {
                    Section { LinkHero(peer: peer) }.phoneRows()
                    Section(T("Комп'ютер")) {
                        LabeledContent(peer.name, value: peer.host)
                        if link.status == .connected {
                            if player.current != nil {
                                Button { link.playOnComputer() } label: { Label(T("Грати на комп'ютері"), systemImage: "laptopcomputer") }
                            }
                            if link.remotePlaying {
                                Button { link.listenHere() } label: { Label(T("Слухати тут"), systemImage: "iphone") }
                            }
                        } else {
                            Button(T("З'єднатися")) { link.connect() }
                        }
                        Button(T("Забути"), role: .destructive) { link.forget() }
                    }.phoneRows()
                }
                Section {
                    TextField(T("Адреса комп'ютера, напр. 192.168.1.20"), text: $address)
                        .keyboardType(.numbersAndPunctuation).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button(link.peers.isEmpty ? T("Під'єднати комп'ютер") : T("Під'єднати інший комп'ютер")) { link.pair(host: address) }
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text(T("Під'єднати комп'ютер"))
                } footer: {
                    Text(T("На комп'ютері в Privacy Music натисніть кнопку пристроїв біля гучності й увімкніть «Пристрої поруч» — там буде показано його адресу. iPhone попросить дозволу на доступ до локальної мережі."))
                }.phoneRows()
                Section {
                    Toggle(T("Синхронізація"), isOn: $link.syncOn)
                    if link.syncOn {
                        ForEach(rows.indices, id: \.self) { i in DirectionRow(cat: rows[i].0, title: rows[i].1, icon: rows[i].2) }
                        Button(T("Синхронізувати зараз")) { link.syncNow() }.disabled(link.status != .connected)
                        if let d = link.lastSync { Text(T("Останній обмін: {0}", d.formatted(date: .omitted, time: .shortened))).font(.footnote).foregroundStyle(.secondary) }
                    }
                } footer: {
                    Text(T("Вибір однаковий на обох пристроях: змінили тут — зміниться й на комп'ютері. Файли, що є лише на телефоні, не передаються."))
                }.phoneRows()
            }
        }
        .navigationTitle(T("Пристрої поруч"))
    }

    private var rows: [(String, String, String)] {
        [("likes", T("Вподобані пісні"), "hand.thumbsup"), ("playlists", T("Плейлисти"), "music.note.list"),
         ("eq", T("Пресети еквалайзера"), "slider.vertical.3")]
    }

    @ViewBuilder private var statusSection: some View {
        switch link.status {
        case .pairing(let code):
            Section(T("Перевірте код")) {
                Text(T("Перевірте, що на комп'ютері показано той самий код:"))
                Text(verbatim: String(code.prefix(3)) + " " + String(code.suffix(3))).font(.system(size: 40, weight: .heavy, design: .rounded)).frame(maxWidth: .infinity)
                Text(T("Якщо коди відрізняються, хтось у мережі намагається втрутитися — скасуйте.")).font(.footnote).foregroundStyle(.secondary)
                Button(T("Код збігається")) { link.confirmPairing(true) }
                Button(T("Скасувати"), role: .cancel) { link.confirmPairing(false) }
            }.phoneRows()
        case .connecting:
            Section { HStack { ProgressView(); Text(T("З'єднання…")).padding(.leading, 8) } }.phoneRows()
        case .connected:
            Section { Label(T("З'єднано"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }.phoneRows()
        case .failed(let msg):
            Section { Text(msg).foregroundStyle(.secondary) }.phoneRows()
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
                    .overlay { if link.status == .connecting { ProgressView().controlSize(.small) } }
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
                    CoverView(track: song.track, size: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                    Text(T("Грає: {0}", song.title)).font(.footnote).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 8)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: link.status)
    }
}
