#if PM_DIAGNOSTICS
import SwiftUI

/// Developer-only rows of the diagnostics screen (not translated; removed with PM_DIAGNOSTICS).
struct DiagSections: View {
    @AppStorage(DiagLog.collectKey) private var collect = true
    @AppStorage(DiagLog.titlesKey) private var titles = false
    @State private var filter = "усі"
    @State private var lines: [String] = []
    @State private var report: Report?
    @State private var failure: String?

    private struct Report: Identifiable {
        let file: URL
        var id: URL { file }
    }

    var body: some View {
        Section {
            Toggle(isOn: $collect) { Text(verbatim: "Збирати діагностику") }
            Toggle(isOn: $titles) { Text(verbatim: "Додавати назви пісень у звіт") }
                .onChange(of: titles) { _, on in
                    if on { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: DiagLog.titlesSinceKey) }
                }
            if titles { Text(verbatim: "Звіт міститиме назви пісень").font(.footnote).foregroundStyle(.red) }
            // One button: the file is made and the system's window opens. A ShareLink with a tap gesture of its
            // own did nothing on the phone.
            Button { share() } label: { Text(verbatim: "Поділитися звітом") }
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
                ForEach(["усі", "start", "length", "transition", "substitute", "error", "version", "system", "hang"], id: \.self) {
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
        let stamp = Int(Date().timeIntervalSince1970)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("PrivacyMusic-diag-\(stamp).txt")
        let text = DiagLog.shared.report(header: DiagSystem.header())
        do {
            try Data(text.utf8).write(to: file, options: .atomic)
            failure = nil
            report = Report(file: file)
        } catch {
            failure = "Не вдалося створити звіт: " + error.localizedDescription
        }
        reload()
    }
}

private struct DiagShare: UIViewControllerRepresentable {
    let file: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
