#if PM_DIAGNOSTICS
import SwiftUI

/// The report and its switches. What is technical is in the file only, not on the screen.
struct DiagSections: View {
    private let onClear: () -> Void
    @AppStorage(DiagLog.collectKey) private var collect = true
    @AppStorage(DiagLog.titlesKey) private var titles = false
    @State private var report: DiagShareItem?
    @State private var failure: String?

    init(onClear: @escaping () -> Void) { self.onClear = onClear }

    var body: some View {
        Section {
            // One button: the file is made and the system's window opens. A ShareLink with a tap gesture of its
            // own did nothing on the phone.
            Button { share() } label: { Text(T("Поділитися звітом")) }
                .accessibilityIdentifier("diag.share")
                // On the button, not the section: a section hands its modifiers to every row. The names switch
                // goes off after one share.
                .sheet(item: $report, onDismiss: {
                    guard titles else { return }
                    UserDefaults.standard.set(0, forKey: DiagLog.titlesSinceKey)
                    titles = false
                }) { DiagShare(file: $0.file).ignoresSafeArea() }
            if let failure { Text(verbatim: failure).font(.footnote).foregroundStyle(.red) }
            Toggle(isOn: $titles) { Text(T("Додати назви пісень у звіт")) }.tint(PhonePalette().switchTint)
                .onChange(of: titles) { _, on in
                    if on { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: DiagLog.titlesSinceKey) }
                }
            Toggle(isOn: $collect) { Text(T("Вести журнал")) }.tint(PhonePalette().switchTint)
            Button(role: .destructive) {
                DiagLog.shared.clear()
                Diag.log("session", ["build": DiagSummary.build])
                onClear()
            } label: { Text(T("Очистити журнал")) }
        } footer: {
            Text(titles ? T("У звіті будуть назви пісень. Посилань і адрес у ньому немає.")
                 : T("У звіті немає назв пісень, посилань і адрес. Він лежить лише на телефоні, доки ви самі його не надішлете."))
        }.phoneRows()
        .onAppear { if titles && !DiagLog.titlesOn() { titles = false } }
    }

    private func share() {
        if let file = DiagReport.file() {
            failure = nil
            report = DiagShareItem(file: file)
        } else {
            failure = T("Не вдалося створити звіт.")
        }
    }
}

/// What is good and what is wrong, in plain words: this build above, the builds before it folded away.
struct DiagSummarySection: View {
    @State private var summary: DiagSummary?
    @State private var older: DiagSummary?
    @State private var showOlder = false

    var body: some View {
        Section {
            if let summary {
                Text(verbatim: summary.verdict).font(.headline).fixedSize(horizontal: false, vertical: true)
                ForEach(summary.rows) { row($0) }
            } else {
                // On a row, not the section: an empty section has nothing that appears.
                ProgressView().task {
                    let parts = await Task.detached(priority: .userInitiated) {
                        DiagSummary.report(of: DiagLog.shared)
                    }.value
                    older = parts.older
                    summary = parts.summary
                }
            }
        } header: { Text(T("Ця версія застосунку")) }.phoneRows()
        if let older {
            Section {
                DisclosureGroup(isExpanded: $showOlder) {
                    ForEach(older.rows) { row($0) }
                } label: { Text(T("Попередні версії")) }
            }.phoneRows()
        }
    }

    /// Title over text, never side by side: large text stays readable.
    private func row(_ row: DiagSummary.Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PD.gap) {
            Image(systemName: row.good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(row.good ? Color.green : Color.orange)
                .accessibilityLabel(row.good ? T("Добре") : T("Є проблема"))
            VStack(alignment: .leading, spacing: PD.tight / 2) {
                Text(verbatim: row.title).font(.body.weight(.semibold))
                Text(verbatim: row.detail).font(.subheadline)
                if !row.last.isEmpty {
                    Text(verbatim: row.last).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
#endif
