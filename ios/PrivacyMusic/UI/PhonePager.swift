import SwiftUI
import Observation

/// The phone's tabs as pages that slide under the finger, with the app's own glass tab bar (F4).
/// Settings → Sound and transitions → Classic navigation brings the system tabs back.
@available(iOS 18.0, *)
struct PhonePager<Page: View, Accessory: View>: View {
    var palette = PhonePalette()
    @Binding var page: Int
    let items: [(title: String, symbol: String)]
    @ViewBuilder let content: (Int) -> Page
    @ViewBuilder let accessory: () -> Accessory

    @State private var position: Int? = 0
    /// Read only by the highlight: a swipe redraws the capsule, not the pages.
    @State private var progress = PagerProgress()
    /// Tabs with a page pushed over their root: swiping there belongs to "back".
    @State private var pushed: Set<Int> = []
    /// A tab is built the first time it comes into view, so launch does no extra work.
    @State private var mounted: Set<Int> = [0]
    @State private var resets: [Int: Int] = [:]
    @State private var barHeight: CGFloat = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            pages
            VStack(spacing: PD.tight / 2) {
                accessory()
                bar.padding(.horizontal, PD.margin)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
    }

    /// Pages are sized from the whole screen: `containerRelativeFrame` leaves the safe areas out of the size and the
    /// pages ended above a black strip.
    private var pages: some View {
        GeometryReader { screen in
            strip(screen.size)
        }
        .ignoresSafeArea()
    }

    private func strip(_ size: CGSize) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(items.indices, id: \.self) { index in
                    ZStack {
                        if mounted.contains(index) { stack(index) } else { PhoneBackdrop() }
                    }
                    .frame(width: size.width, height: size.height)
                    .id(index)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $position)
        .scrollDisabled(pushed.contains(page))
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.x / max(1, geometry.containerSize.width)
        } action: { _, value in
            progress.value = value
            let low = max(0, Int(value.rounded(.down))), high = max(0, Int(value.rounded(.up)))
            let near: Set<Int> = [min(low, items.count - 1), min(high, items.count - 1)]
            if !mounted.isSuperset(of: near) { mounted.formUnion(near) }
        }
        .onAppear {
            // The tab chosen before the pager came (Classic navigation switched off on another tab).
            mounted.insert(page)
            if position != page { position = page }
        }
        .onChange(of: position) { _, value in
            if let value, value != page { page = value }
        }
        .onChange(of: page) { _, value in
            mounted.insert(value)
            if position != value { withAnimation(PM.standard) { position = value } }
        }
    }

    private func stack(_ index: Int) -> some View {
        NavigationStack {
            content(index)
                .background(BarMargins().frame(width: 0, height: 0))
                .phoneSurface()
                .musicDestinations()
                .onAppear { pushed.remove(index) }
                .onDisappear { pushed.insert(index) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: barHeight) }
        .id(resets[index, default: 0])
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                Button { tap(index) } label: {
                    VStack(spacing: 2) { // optical: icon over its caption
                        Image(systemName: items[index].symbol).font(.system(size: 19, weight: .semibold))
                        Text(items[index].title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(page == index ? palette.tint : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: PD.rowArt)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(items[index].title)
                // XCUITest does not report this bar as a TabBar element, so the UI tests find the tabs by this.
                .accessibilityIdentifier("tab.\(index)")
                .accessibilityAddTraits(page == index ? .isSelected : [])
            }
        }
        // The highlight follows the finger.
        .background(alignment: .leading) {
            PagerHighlight(progress: progress, count: items.count, color: palette.tint.opacity(0.22))
        }
        .padding(4) // optical: highlight inside the capsule
        .phoneGlass(radius: (PD.rowArt + 8) / 2)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func tap(_ index: Int) {
        if page == index {
            // A second tap on the open tab returns to its first page.
            if pushed.contains(index) { resets[index, default: 0] += 1; pushed.remove(index) }
        } else {
            mounted.insert(index)
            page = index
        }
    }
}

@available(iOS 18.0, *)
@Observable final class PagerProgress {
    /// Pages scrolled from the first one: 0 on the first tab, 1.5 halfway between the second and the third.
    var value: CGFloat = 0
}

@available(iOS 18.0, *)
private struct PagerHighlight: View {
    let progress: PagerProgress
    let count: Int
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width / CGFloat(max(1, count))
            Capsule().fill(color)
                .frame(width: width)
                .offset(x: min(CGFloat(count - 1), max(0, progress.value)) * width)
        }
    }
}

/// Inside the paging strip the navigation bar gets no side margin, and large titles sat on the screen's edge.
private struct BarMargins: UIViewControllerRepresentable {
    final class Probe: UIViewController {
        override func didMove(toParent parent: UIViewController?) { super.didMove(toParent: parent); apply() }
        override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); apply() }

        private func apply() {
            guard let bar = navigationController?.navigationBar else { return }
            bar.preservesSuperviewLayoutMargins = true
            bar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0,
                                                                   trailing: 16) // the system’s own
        }
    }

    func makeUIViewController(context: Context) -> Probe { Probe() }
    func updateUIViewController(_ controller: Probe, context: Context) {}
}
