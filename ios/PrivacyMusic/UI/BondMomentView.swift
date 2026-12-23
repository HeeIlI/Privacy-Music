import SwiftUI

/// The day a ring closes: one quiet screen, no confetti and no vibration.
struct BondMomentView: View {
    let artist: TasteArtist
    let bond: ArtistBond
    var palette = PhonePalette()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var photo: UIImage?
    @State private var reveal = 0.0
    @State private var shown = false
    @State private var glow = 0.0
    @State private var sharing = false

    private var hours: Int { Int(ArtistBond.hours[max(0, bond.ring.rawValue - 1)]) }

    var body: some View {
        ZStack {
            backdrop
            ScrollView {
                VStack(spacing: PD.tight) {
                    BondPortrait(artist: artist, bond: bond, size: 184, line: 4, photo: 164, reveal: reveal)
                        .shadow(color: palette.tint.opacity(glow), radius: 24)
                        .padding(.top, 110)
                        .padding(.bottom, 28)
                    Text(verbatim: artist.shownName).font(.subheadline).foregroundStyle(palette.secondaryText)
                    Text(bond.ring.title ?? "").font(.largeTitle.weight(.heavy)).accessibilityAddTraits(.isHeader)
                    Group {
                        Text(T("{0} годин музики з {1}.", hours, Bonds.date(bond.since, year: false)))
                        Text(T("Кільце {0} з 3 замкнулося.", bond.ring.rawValue))
                    }
                    .font(.body).opacity(0.9)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, PD.margin)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom) { buttons }
        .opacity(shown ? 1 : 0)
        .sheet(isPresented: $sharing) { BondShareSheet(artist: artist, bond: bond).phoneSheet() }
        .task { photo = await Bonds.picture(artist, side: 540) }
        .task { await appear() }
    }

    private func appear() async {
        if reduceMotion {
            reveal = 1
            withAnimation(.easeOut(duration: 0.2)) { shown = true }
            return
        }
        withAnimation(.easeOut(duration: 0.2)) { shown = true }
        withAnimation(.easeInOut(duration: 0.9)) { reveal = 1 }
        try? await Task.sleep(for: .seconds(0.9))
        glow = 0.5
        withAnimation(.easeOut(duration: 0.6)) { glow = 0.25 }
    }

    private var backdrop: some View {
        palette.base
            .overlay {
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .blur(radius: 60).saturation(1.4).opacity(palette.dark ? 0.7 : 0.55)
                }
            }
            .overlay(palette.base.opacity(palette.dark ? 0.45 : 0.35))
            .clipped()
            .ignoresSafeArea()
    }

    private var buttons: some View {
        HStack(spacing: PD.gap) {
            Button { dismiss() } label: {
                Text(T("Готово")).font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .phoneGlass(radius: 26, interactive: true)
            }
            .accessibilityIdentifier("bond.done")
            Button { sharing = true } label: {
                Text(T("Поділитися")).font(.body.weight(.semibold))
                    .foregroundStyle(palette.base)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Color.primary, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, PD.margin)
        .padding(.bottom, PD.tight)
    }
}
