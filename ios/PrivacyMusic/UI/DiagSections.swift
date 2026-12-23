#if PM_DIAGNOSTICS
import SwiftUI

/// Developer-only rows of the diagnostics screen (not translated; removed with PM_DIAGNOSTICS).
struct DiagSections: View {
    @AppStorage(DiagLog.collectKey) private var collect = true
    @AppStorage(DiagLog.titlesKey) private var titles = false
    @State private var filter = "усі"
    @State private var lines: [String] = []
    @State private var report: URL?

    var body: some View {
        Section {
            Toggle(isOn: $collect) { Text(verbatim: "Збирати діагностику") }
            Toggle(isOn: $titles) { Text(verbatim: "Додавати назви пісень у звіт") }
                .onChange(of: titles) { _, on in
                    if on { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: DiagLog.titlesSinceKey) }
                    report = nil
                }
            Button { prepare() } label: { Text(verbatim: "Підготувати звіт") }
            if let report {
                if titles { Text(verbatim: "Звіт містить назви пісень").font(.footnote).foregroundStyle(.red) }
                // The switch goes off after the first share; the prepared file keeps what it was made with.
                ShareLink(item: report) { Text(verbatim: "Поділитися звітом") }
                    .simultaneousGesture(TapGesture().onEnded { UserDefaults.standard.set(0, forKey: DiagLog.titlesSinceKey) })
            }
            Button(role: .destructive) {
                DiagLog.shared.clear()
                report = nil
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

    private func prepare() {
        let stamp = Int(Date().timeIntervalSince1970)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("PrivacyMusic-diag-\(stamp).txt")
        let text = DiagLog.shared.report(header: DiagSystem.header())
        report = (try? Data(text.utf8).write(to: file, options: .atomic)) == nil ? nil : file
        reload()
    }
}
#endif
