import SwiftUI

extension View {
    /// The offer to share a report after something went wrong. Nothing without PM_DIAGNOSTICS.
    func diagOffer() -> some View {
        #if PM_DIAGNOSTICS
        return modifier(DiagOfferBanner())
        #else
        return self
        #endif
    }

    /// Notes tab changes and the player opening, and watches their animations for late frames.
    func diagTrace(tab: String, player: Bool) -> some View {
        #if PM_DIAGNOSTICS
        return onChange(of: tab) { _, value in
            Diag.log("action", ["tab": value])
            DiagHitch.shared.watch("tab")
        }
        .onChange(of: player) { _, shown in
            Diag.log("action", ["player": shown ? "open" : "close"])
            DiagHitch.shared.watch(shown ? "playerOpen" : "playerClose")
        }
        #else
        return self
        #endif
    }
}

#if PM_DIAGNOSTICS
import UIKit

/// At most one offer per launch, and none for six hours after "not now".
@MainActor
final class DiagOffer: ObservableObject {
    static let shared = DiagOffer()
    static let quietKey = "phone.diagOfferClosed"
    @Published private(set) var message: String?
    private var offered = false

    func suggest(_ text: String) {
        #if DEBUG
        // UI tests close and reopen the app all the time and take pictures of the screens.
        let arguments = ProcessInfo.processInfo.arguments
        let testing = arguments.contains { $0.hasPrefix("-uiTest") || $0 == "-ui_lang" }
        if testing && !arguments.contains("-uiTestDiagOffer") { return }
        #endif
        let closed = UserDefaults.standard.double(forKey: Self.quietKey)
        guard !offered, Date().timeIntervalSince1970 - closed > 6 * 3600 else { return }
        offered = true
        message = text
    }

    func close() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.quietKey)
        message = nil
    }

    func done() { message = nil }
}

/// The report as a file, ready for the system's share window.
@MainActor
enum DiagReport {
    static func file() -> URL? {
        let stamp = Int(Date().timeIntervalSince1970)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("PrivacyMusic-diag-\(stamp).txt")
        let parts = DiagSummary.report(of: DiagLog.shared)
        let old = parts.older
        let older = "older builds: exits=\(old.exits) hitches=\(old.hitches.count) hangs=\(old.hangs.count) fails=\(old.failures)"
        let header = parts.summary.text + [older, ""] + DiagSystem.header()
        let text = DiagLog.shared.report(header: header)
        do {
            try Data(text.utf8).write(to: file, options: .atomic)
            return file
        } catch {
            return nil
        }
    }
}

struct DiagShareItem: Identifiable {
    let file: URL
    var id: URL { file }
}

struct DiagShare: UIViewControllerRepresentable {
    let file: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct DiagOfferBanner: ViewModifier {
    @ObservedObject private var offer = DiagOffer.shared
    @State private var report: DiagShareItem?
    var palette = PhonePalette()

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let message = offer.message { card(message) }
            }
            .sheet(item: $report, onDismiss: { offer.done() }) { DiagShare(file: $0.file).ignoresSafeArea() }
    }

    private func card(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: PD.gap) {
            Text(verbatim: message).font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: PD.tight) {
                Button {
                    if let file = DiagReport.file() { report = DiagShareItem(file: file) }
                } label: {
                    Text(T("Поділитися звітом")).lineLimit(2).multilineTextAlignment(.center)
                        .foregroundStyle(palette.onTint)
                        .padding(.horizontal, PD.tight).frame(maxWidth: .infinity, minHeight: PD.hit)
                        .background(palette.tint, in: Capsule())
                }
                .accessibilityIdentifier("diag.offer.share")
                Button { offer.close() } label: {
                    Text(T("Не зараз")).lineLimit(2).multilineTextAlignment(.center)
                        .padding(.horizontal, PD.tight).frame(maxWidth: .infinity, minHeight: PD.hit)
                        .background(Color.primary.opacity(0.10), in: Capsule())
                }
                .accessibilityIdentifier("diag.offer.close")
            }
            .font(.subheadline.weight(.semibold))
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .buttonStyle(.plain)
        .padding(PD.gap + PD.tight / 2)
        .phoneGlass(radius: PD.cardRadius, backing: true)
        // The offer lies over a screen's title and has to be read at any glass setting (frames of run 51448241924).
        .background(palette.base.opacity(0.92), in: RoundedRectangle(cornerRadius: PD.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        .padding(.horizontal, PD.margin)
        .padding(.top, PD.tight)
    }
}
#endif
