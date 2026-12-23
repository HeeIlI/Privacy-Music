import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PhoneBackupView: View {
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        PhonePage(title: T("Резервні копії")) {
            PhoneCard {
                PhoneRow(T("Що входить у копію")) {
                    InfoTip(title: T("Що входить у копію"), text: phoneText("У копію входять лише вподобані пісні та плейлисти YouTube Music. Аудіофайли, власні обкладинки, історія й статистика залишаються на пристрої.", "Only liked songs and YouTube Music playlists are backed up. Audio files, custom artwork, history and statistics stay on your device."))
                }
                PhoneDivider()
                PhoneRow(T("Вподобані"), value: "\(music.liked.count)")
                PhoneDivider()
                PhoneRow(T("Плейлисти"), value: "\(music.playlists.count)")
            }
            BackupSections()
        }
    }
}

/// Make a copy in a file, restore from a file or from a copy kept on the iPhone.
struct BackupSections: View {
    @EnvironmentObject private var music: MusicLibrary
    @State private var snapshots: [LibrarySnapshots.Entry] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            PhoneCard(title: T("Створити копію")) {
                link(phoneText("Експорт із ключем (.pmbackup)", "Export with key (.pmbackup)"), "lock.doc") {
                    BackupExportView(encrypted: true)
                }
                PhoneDivider(icon: true)
                link(phoneText("Експорт без шифрування (.json)", "Export unencrypted (.json)"), "lock.open") {
                    BackupExportView(encrypted: false)
                }
            }
            .disabled(music.liked.isEmpty && music.playlists.isEmpty)
            PhoneCard(title: phoneText("Імпорт медіатеки", "Import library")) {
                link(T("Відновити з файлу"), "arrow.down.doc") { BackupImportView() }
            }
            if !snapshots.isEmpty {
                PhoneCard(title: T("Відновити копію")) {
                    ForEach(snapshots) { snapshot in
                        link(snapshot.date.formatted(.dateTime.day().month().year().hour().minute()), "clock.arrow.circlepath") {
                            BackupImportView(initialFile: snapshot.url)
                        }
                        PhoneDivider(icon: true)
                    }
                }
            }
        }
        // onAppear also runs when returning from export or import, so the list refreshes after a new copy or a restore.
        .onAppear { snapshots = LibrarySnapshots.list() }
    }

    private func link<Destination: View>(_ title: String, _ symbol: String,
                                         @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink { destination().phoneBack() } label: { PhoneRow(title, symbol: symbol, chevron: true) }
            .buttonStyle(PhoneRowStyle())
    }
}

struct BackupDocument: FileDocument {
    static let encryptedType = UTType(importedAs: "io.github.ceooffameindustry.privacymusic.backup", conformingTo: .data)
    static var readableContentTypes: [UTType] { [encryptedType, .json] }
    let data: Data

    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw BackupError.badPayload }
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct BackupExportView: View {
    @EnvironmentObject private var music: MusicLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let encrypted: Bool
    /// Hand the file to the paired computer instead of saving it through Files.
    let toComputer: Bool
    init(encrypted: Bool, toComputer: Bool = false) { self.encrypted = encrypted; self.toComputer = toComputer }
    @State private var key = Backup.recoveryKey()
    @State private var confirmed = false
    @State private var copied = false
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var busy = false
    @State private var failed = false
    @State private var done = false

    var body: some View {
        Form {
            if encrypted {
                Section {
                    Text(Backup.formatKey(key))
                        .font(.body.monospaced()).privacySensitive()
                        .redacted(reason: phase == .active ? [] : .placeholder)
                    Button {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: Backup.formatKey(key)]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                        copied = true
                    } label: {
                        Label(copied ? T("Ключ скопійовано") : T("Копіювати"), systemImage: "doc.on.doc")
                    }
                    Toggle(phoneText("Ключ збережено в надійному місці", "I saved my key in a safe place"), isOn: $confirmed)
                } header: {
                    Text(T("Ключ відновлення"))
                } footer: {
                    Text(T("Без цього ключа копію не відкрити. Він показується лише зараз: збережіть його в менеджері паролів або запишіть."))
                }.phoneRows()
            } else {
                Section {
                    Label(T("Кожен, хто має доступ до файлу, може прочитати його вміст."), systemImage: "exclamationmark.triangle")
                }.phoneRows()
            }
            Section {
                Button { export() } label: {
                    HStack {
                        Label(toComputer ? T("Зберегти копію на ПК") : T("Зберегти резервну копію"),
                              systemImage: toComputer ? "laptopcomputer.and.arrow.down" : "square.and.arrow.up")
                        Spacer()
                        if busy { ProgressView() } else { Text(encrypted ? ".pmbackup" : ".json").foregroundStyle(.secondary) }
                    }
                }
                .disabled(busy || exporting || done || (encrypted && !confirmed))
                if failed {
                    Label(T("Не вдалося створити копію"), systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                }
            }.phoneRows()
        }
        .phoneSurface()
        .navigationTitle(encrypted ? T("Зашифрована резервна копія") : T("Без шифрування"))
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $exporting, document: document,
                      contentType: encrypted ? BackupDocument.encryptedType : .json,
                      defaultFilename: "PrivacyMusic-\(Date.now.ISO8601Format().prefix(10))") { result in
            document = nil
            switch result {
            case .success: done = true
            case .failure: failed = true
            }
        }
        .alert(T("Готово"), isPresented: $done) {
            Button(T("Закрити")) { dismiss() }
        }
    }

    private func export() {
        let snapshot = BackupLibrary(music)
        let protection: Backup.Protection = encrypted ? .encrypted(key) : .plain
        busy = true
        failed = false
        Task {
            defer { busy = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try Backup.export(snapshot, protection: protection)
                }.value
                guard toComputer else {
                    document = BackupDocument(data)
                    exporting = true
                    return
                }
                if await Link.shared.saveToComputer(data) { done = true } else { failed = true }
            } catch { failed = true }
        }
    }
}
