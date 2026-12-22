import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PhoneBackupView: View {
    @EnvironmentObject private var music: MusicLibrary

    var body: some View {
        Form {
            Section {
                LabeledContent(T("Вподобані"), value: "\(music.liked.count)")
                LabeledContent(T("Плейлисти"), value: "\(music.playlists.count)")
            } header: {
                HStack {
                    Text(T("Що входить у копію"))
                    Spacer()
                    InfoTip(title: T("Що входить у копію"), text: phoneText("У копію входять лише вподобані пісні та плейлисти YouTube Music. Аудіофайли, власні обкладинки, історія й статистика залишаються на пристрої.", "Only liked songs and YouTube Music playlists are backed up. Audio files, custom artwork, history and statistics stay on your device."))
                }
            }.phoneRows()
            BackupSections()
        }
        .phoneSurface()
        .navigationTitle(T("Резервні копії")).phonePageTitle()
    }
}

/// Make a copy in a file, restore from a file or from a copy kept on the iPhone.
struct BackupSections: View {
    @EnvironmentObject private var music: MusicLibrary
    @State private var snapshots: [LibrarySnapshots.Entry] = []

    var body: some View {
        Group {
            Section(T("Створити копію")) {
                NavigationLink {
                    BackupExportView(encrypted: true).phoneBack()
                } label: {
                    Label(phoneText("Експорт із ключем (.pmbackup)", "Export with key (.pmbackup)"), systemImage: "lock.doc")
                }
                NavigationLink {
                    BackupExportView(encrypted: false).phoneBack()
                } label: {
                    Label(phoneText("Експорт без шифрування (.json)", "Export unencrypted (.json)"), systemImage: "lock.open")
                }
            }.phoneRows()
            .disabled(music.liked.isEmpty && music.playlists.isEmpty)
            Section(phoneText("Імпорт медіатеки", "Import library")) {
                NavigationLink {
                    BackupImportView().phoneBack()
                } label: {
                    Label(T("Відновити з файлу"), systemImage: "arrow.down.doc")
                }
            }.phoneRows()
            if !snapshots.isEmpty {
                Section(T("Відновити копію")) {
                    ForEach(snapshots) { snapshot in
                        NavigationLink {
                            BackupImportView(initialFile: snapshot.url).phoneBack()
                        } label: {
                            Label { Text(snapshot.date, format: .dateTime.day().month().year().hour().minute()) }
                                icon: { Image(systemName: "clock.arrow.circlepath") }
                        }
                    }
                }.phoneRows()
            }
        }
        // onAppear also runs when returning from export or import, so the list refreshes after a new copy or a restore.
        .onAppear { snapshots = LibrarySnapshots.list() }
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
