#if PM_DIAGNOSTICS
import SwiftUI

/// Developer-only rows of the diagnostics screen (not translated; removed with PM_DIAGNOSTICS).
struct DiagSections: View {
    @AppStorage(DiagLog.collectKey) private var collect = true
    @AppStorage(DiagLog.titlesKey) private var titles = false
    @State private var filter = "усі"
    @State private var lines: [String] = []
    @State private var report: DiagShareItem?
    @State private var failure: String?

    var body: some View {
        Section {
            Toggle(isOn: $collect) { Text(verbatim: "Збирати діагностику") }.tint(PhonePalette().switchTint)
            Toggle(isOn: $titles) { Text(verbatim: "Додавати назви пісень у звіт") }.tint(PhonePalette().switchTint)
                .onChange(of: titles) { _, on in
                    if on { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: DiagLog.titlesSinceKey) }
                }
            if titles { Text(verbatim: "Звіт міститиме назви пісень").font(.footnote).foregroundStyle(.red) }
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
            Button(role: .destructive) {
                DiagLog.shared.clear()
                reload()
            } label: { Text(verbatim: "Очистити журнал") }
        } footer: {
            Text(verbatim: titles ? "У звіті є назви пісень. Посилань і адрес немає."
                 : "У звіті немає назв, посилань і адрес.")
        }.phoneRows()
        Section {
            Picker(selection: $filter) {
                ForEach(["усі", "start", "started", "fail", "stall", "hitch", "hang", "exit", "action", "length", "transition",
                         "substitute", "error", "version", "system"], id: \.self) {
                    Text(verbatim: $0).tag($0)
                }
            } label: { Text(verbatim: "Журнал") }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line).font(.caption.monospaced())
            }
        }.phoneRows()
        .onAppear {
            if titles && !DiagLog.titlesOn() { titles = false }
            reload()
        }
        .onChange(of: filter) { _, _ in reload() }
    }

    private func reload() {
        let events = DiagLog.shared.events.filter { filter == "усі" || $0.kind == filter }
        lines = events.suffix(50).reversed().map(DiagLog.shared.line)
    }

    private func share() {
        if let file = DiagReport.file() {
            failure = nil
            report = DiagShareItem(file: file)
        } else {
            failure = T("Не вдалося створити звіт.")
        }
        reload()
    }
}

/// What is wrong, in plain words, above everything else on the diagnostics screen.
struct DiagSummarySection: View {
    @State private var summary: DiagSummary?

    var body: some View {
        Section {
            if let summary {
                Text(verbatim: summary.verdict).font(.headline).fixedSize(horizontal: false, vertical: true)
                ForEach(summary.rows) { row in
                    LabeledContent(row.title, value: row.value)
                }
            }
        } header: { Text(T("Підсумок")) } footer: {
            Text(T("Зберігається лише на цьому пристрої. Нікуди не надсилається, доки ви самі не поділитесь звітом."))
        }.phoneRows()
        .onAppear { summary = DiagSummary.report(of: DiagLog.shared).summary }
    }
}
#endif
