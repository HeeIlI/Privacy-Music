import SwiftUI

/// Why a song does not play, in the app's own style above the mini player (J10): no system alert, no auto-skip.
struct PlaybackIssueCard: View {
    var palette = PhonePalette()
    let track: Track
    let reason: String
    let canRetry: Bool
    /// YouTube web player, another version, YouTube itself: only online and for a YouTube song.
    let youtube: URL?
    let skip: () -> Void
    let retry: () -> Void
    let watch: () -> Void
    let alternative: () -> Void
    let close: () -> Void
    @Environment(\.openURL) var openURL

    var body: some View {
        VStack(spacing: PD.gap) {
            HStack(spacing: PD.gap) {
                CoverView(track: track, size: PD.hit)
                VStack(alignment: .leading, spacing: PD.tight / 4) {
                    Text(track.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(verbatim: reason).font(.footnote).foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").font(.footnote.bold())
                        .frame(width: PD.chipHeight - PD.tight, height: PD.chipHeight - PD.tight)
                        .background(Color.primary.opacity(0.10), in: Circle())
                        .frame(width: PD.hit, height: PD.hit).contentShape(Rectangle())
                }
                .accessibilityLabel(T("Закрити"))
            }
            // One row when the names fit whole, otherwise one under the other: never "Try ag…".
            ViewThatFits(in: .horizontal) {
                HStack(spacing: PD.tight) {
                    skipButton.fixedSize()
                    if canRetry { retryButton.fixedSize() }
                    Spacer(minLength: 0)
                    moreMenu
                }
                VStack(alignment: .leading, spacing: PD.tight) {
                    HStack(spacing: PD.tight) {
                        skipButton
                        Spacer(minLength: 0)
                        moreMenu
                    }
                    if canRetry { retryButton }
                }
            }
            .font(.subheadline.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .buttonStyle(.plain)
        .padding(PD.gap + PD.tight / 2)
        .phoneGlass(radius: PD.cardRadius)
        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        .padding(.horizontal, PD.margin)
        .accessibilityElement(children: .contain)
    }

    private var skipButton: some View {
        Button(action: skip) {
            Text(T("Пропустити")).lineLimit(1).foregroundStyle(palette.onTint)
                .padding(.horizontal, PD.gap).frame(minHeight: PD.chipHeight)
                .background(palette.tint, in: Capsule())
        }
    }

    private var retryButton: some View {
        Button(action: retry) {
            Text(T("Спробувати ще раз")).lineLimit(1)
                .padding(.horizontal, PD.gap).frame(minHeight: PD.chipHeight)
                .phoneGlass(radius: PD.cardRadius, interactive: true)
        }
    }

    @ViewBuilder private var moreMenu: some View {
        if let youtube {
            Menu {
                Button(T("Плеєр YouTube тут"), action: watch)
                Button(T("Інша версія"), action: alternative)
                Button("YouTube") { openURL(youtube) }
            } label: {
                Image(systemName: "ellipsis").frame(width: PD.chipHeight, height: PD.chipHeight)
                    .phoneGlass(radius: PD.cardRadius, interactive: true)
            }
            .accessibilityLabel(T("Більше"))
        }
    }
}

/// A short message that needs no answer: a note about playback, or the result of an action (DA4).
struct PhoneToast: View {
    var palette = PhonePalette()
    let text: String
    var symbol = "info.circle"

    var body: some View {
        HStack(spacing: PD.tight) {
            Image(systemName: symbol).foregroundStyle(palette.tint).accessibilityHidden(true)
            Text(verbatim: text).lineLimit(3)
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, PD.gap + PD.tight / 2).padding(.vertical, PD.tight)
        .frame(minHeight: PD.chipHeight)
        .background { PhoneBacking().clipShape(Capsule()) }
        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
        .padding(.horizontal, PD.margin)
    }
}

private struct PhoneToastMessage: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var message: String?
    let symbol: String

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                ZStack {
                    if let message {
                        PhoneToast(text: message, symbol: symbol)
                            .padding(.bottom, PD.overlayBottom)
                            .transition(reduceMotion ? .phoneFade : .move(edge: .bottom).combined(with: .opacity))
                            .onTapGesture { self.message = nil }
                    }
                }
                .animation(PM.sheet, value: message)
            }
            .task(id: message) {
                guard let message else { return }
                UIAccessibility.post(notification: .announcement, argument: message)
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !Task.isCancelled { self.message = nil }
            }
    }
}

extension View {
    /// Shows `message` for 4 seconds above the bars, then clears it.
    func phoneToast(_ message: Binding<String?>, symbol: String = "exclamationmark.circle") -> some View {
        modifier(PhoneToastMessage(message: message, symbol: symbol))
    }
}
