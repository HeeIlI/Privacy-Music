import SwiftUI
import Observation

/// The phone's tabs as pages that slide under the finger, with the app's own glass tab bar (F4).
/// Settings → Sound and transitions → Classic navigation brings the system tabs back.
@available(iOS 18.0, *)
struct PhonePager<Page: View, Accessory: View>: View {
    var palette = PhonePalette()
    @Binding var page: Int
    let items: [(title: String, symbol: String)]
    /// There is a song, so there is a mini player.
    var song = false
    /// «Класична навігація»: the system's bar as the system draws it, with nothing of the app's under it.
    var classic = false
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
    /// How far the dock reaches below the safe area (IMG_0979). Kept in state: reading the window while SwiftUI
    /// builds the body left the pager deaf to its own changes, and the tabs stopped turning the pages.
    @State private var sink: CGFloat = 0
    @State private var barWidth: CGFloat = 0
    /// The tab under a finger dragged along the bar (F28).
    @State private var hovered: Int?
    /// Whether the drag now going on is along the bar; nil until it has moved enough to tell.
    @State private var horizontal: Bool?
    /// True while a finger is on the bar. It falls back by itself when the system cancels the drag, which
    /// never calls `onEnded`, and the capsule stayed between two tabs (F33, A4).
    @GestureState private var touching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.snowSeen) private var seen
    /// The tab that has snow: it follows `page` only once the pages stand still.
    @State private var snowPage = 0
    /// A tap turns the pages through their own scroll view, with the glide of a swipe.
    @State private var scroller = PagerScroller()
    /// Commits a turn whose end was never reported.
    @State private var arrival: Task<Void, Never>?
    /// While Home is arranged the tabs hold still and the dock steps back (HM2).
    @ObservedObject var homeEdit = HomeEditRequest.shared

    var body: some View {
        let _ = Diag.mark("pager")
        ZStack(alignment: .bottom) {
            pages
            VStack(spacing: PD.tight) {
                // On iOS 26 the bar and the mini player over it are the system's own (IMG_1017): a lone bar hugs
                // its captions, and only a tab view with a bottom accessory gives it the mini player's width.
                if #available(iOS 26.0, *) {
                    SystemDock(progress: progress, page: page, items: items, tint: palette.tint, song: song,
                               select: tap, accessory: accessory())
                        .frame(height: 49 + sink + (song ? SystemDock<Accessory>.accessoryRoom : 0))
                        // Under 100 % on the glass slider the theme gathers under the system's capsule, which the
                        // system itself cannot make denser.
                        .background(alignment: .bottom) {
                            Capsule().fill(palette.base.opacity(classic ? 0 : 0.8 * palette.opacity))
                                .frame(height: 62)
                                .padding(.horizontal, PD.margin)
                                .padding(.bottom, max(0, sink - 13))
                                .allowsHitTesting(false)
                        }
                        .padding(.horizontal, -PD.margin)
                } else {
                    accessory()
                    bar
                }
            }
            .padding(.horizontal, PD.margin)
            .opacity(homeEdit.active ? 0.45 : 1)
            // While Home is arranged the dock takes a touch and does nothing with it: passing it through opened
            // the sheet of whatever section lay under the dimmed bar.
            .overlay { if homeEdit.active { Color.clear.contentShape(Rectangle()).onTapGesture {} } }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("phone.dock")
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                var inset: CGFloat = 0
                if #available(iOS 26.0, *) { inset = PhoneWindow.bottomInset }
                sink = inset
                barHeight = max(0, height - inset)
            }
            // What scrolls under the dock fades into the theme: page text was read through both glasses and ran
            // into the captions (F35.1, IMG_0979).
            .background(alignment: .top) {
                // Light: the glass does the blurring. At 0.85–0.94 the mini player sat on a dark slab (IMG_0988).
                // It follows the glass slider.
                LinearGradient(stops: [.init(color: palette.base.opacity(0), location: 0),
                                       .init(color: palette.base.opacity(0.2 + 0.6 * palette.opacity), location: 0.35),
                                       .init(color: palette.base.opacity(0.35 + 0.6 * palette.opacity), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .padding(.top, -40)
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
                    .opacity(classic ? 0 : 1)
            }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            // Down into the home indicator's area, where the system bar keeps its own room.
            .padding(.bottom, -sink)
        }
        // Settings asked for Home's edit mode: the pages pushed over the tabs go.
        .onReceive(homeEdit.$count.dropFirst()) { _ in
            for index in pushed { resets[index, default: 0] += 1 }
            pushed = []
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
        ScrollViewReader { proxy in
            scroll(size, proxy)
        }
    }

    /// The pages stopped between two tabs: they finish the way to the nearer one.
    private func settle(_ proxy: ScrollViewProxy) {
        guard let nearest = PagerDrag.unfinished(progress.value, count: items.count), !homeEdit.active else { return }
        // A tap on a far tab names where the pages are going; otherwise the nearer one. `position` lags behind a
        // moving strip, so it is believed only when it is more than a tab away.
        var target = nearest
        if let position, abs(CGFloat(position) - progress.value) > 1 { target = position }
        progress.swiping = false
        withAnimation(PM.standard) { proxy.scrollTo(target, anchor: .leading) }
        position = target
        if page != target { page = target }
    }

    private func watchRest(_ proxy: ScrollViewProxy) {
        guard let nearest = PagerDrag.unfinished(progress.value, count: items.count) else {
            progress.rest?.cancel()
            progress.rest = nil
            progress.watch = nil
            return
        }
        let next = PagerRest(nearest: nearest, finger: progress.finger)
        let restart = progress.watch != next
        progress.watch = next
        progress.deadline = ContinuousClock.now.advanced(by: next.delay)
        guard restart else { return }
        progress.rest?.cancel()
        progress.rest = Task { @MainActor in
            // Motion within the same half-page only moves the deadline. Never settle a slow drag early.
            while !Task.isCancelled {
                let deadline = progress.deadline
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard !Task.isCancelled, progress.watch == next else { return }
                if progress.deadline > ContinuousClock.now { continue }
                progress.rest = nil
                progress.watch = nil
                settle(proxy)
                return
            }
        }
    }

    private func scroll(_ size: CGSize, _ proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(items.indices, id: \.self) { index in
                    ZStack {
                        if mounted.contains(index) { stack(index) } else { PhoneBackdrop() }
                    }
                    .frame(width: size.width, height: size.height)
                    // Only the tab in front has snow.
                    .environment(\.snowSeen, seen && index == snowPage)
                    .id(index)
                }
            }
            .scrollTargetLayout()
            .background(PagerScrollerProbe(scroller: scroller))
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $position)
        .scrollDisabled(pushed.contains(page) || homeEdit.active)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.x / max(1, geometry.containerSize.width)
        } action: { _, value in
            progress.value = value
            let nearest = min(max(0, Int(value.rounded())), items.count - 1)
            if progress.under != nearest { progress.under = nearest }
            if let turning = progress.turning, abs(value - CGFloat(turning)) < 0.002 { arrive(turning) }
            // A let-go capsule waits where it is until the pages reach it; no timer (F33.5).
            if horizontal == nil, let held = progress.drag, abs(value - held) < 0.01 { progress.drag = nil }
            // Watch for pages that stand still between two tabs: a swipe cut short by another gesture, a tap on
            // the bar or a rebuilt screen. A finger resting there is given longer.
            watchRest(proxy)
        }
        .onDisappear {
            progress.rest?.cancel()
            progress.rest = nil
            progress.watch = nil
        }
        .onAppear {
            // The tab chosen before the pager came (Classic navigation switched off on another tab).
            mounted.insert(page)
            snowPage = page
            if position != page { position = page }
        }
        // The tab changes once the pages stand still: changing it mid-swipe rebuilt the screen under the finger.
        .onScrollPhaseChange { _, phase in
            let finger = phase == .interacting || phase == .tracking
            if progress.finger != finger {
                progress.finger = finger
                watchRest(proxy)
            }
            // A finger on the pages takes them over from a tap that is still turning them.
            if progress.finger { stopTurning() }
            if phase == .interacting {
                cancelDrag()
                progress.swiping = true
            }
            if phase == .idle {
                // The end of a tap's turn is `arrive`: here the pages may still be on their way.
                guard progress.turning == nil else { return }
                progress.swiping = false
                if let position, position != page { page = position }
                snowPage = page
                if horizontal == nil { progress.drag = nil }
                settle(proxy)
                mounted.formUnion([max(0, page - 1), page, min(items.count - 1, page + 1)])
            }
        }
        // Every page is built right after launch, not under the first swipe.
        .task {
            try? await Task.sleep(for: .milliseconds(600))
            // Never while the pages move: a page built mid-glide can leave them standing between two tabs.
            while !Task.isCancelled && (progress.finger || progress.swiping || progress.turning != nil) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if !Task.isCancelled { mounted = Set(items.indices) }
        }
        .onChange(of: page) { _, value in
            mounted.insert(value)
            progress.swiping = false
            guard position != value else { return }
            // A change that did not come from the bar («Відкрити пошук» on Home) glides there the same way.
            if !turn(to: value) {
                withAnimation(PM.standard) {
                    proxy.scrollTo(value, anchor: .leading)
                    // Inside the same change: set on its own it could cut the slide short.
                    position = value
                }
            }
        }
    }

    /// Glides the pages to a tab. The tab itself changes when they get there, as after a swipe: changed before,
    /// the screen was rebuilt in the first frame of the motion and the pages jumped.
    private func turn(to index: Int) -> Bool {
        mounted.insert(index)
        progress.turning = index
        guard scroller.turn(to: index, animated: !reduceMotion) else {
            progress.turning = nil
            return false
        }
        #if PM_DIAGNOSTICS
        DiagHitch.shared.watch("tab")
        #endif
        arrival?.cancel()
        arrival = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled, progress.turning == index else { return }
            scroller.turn(to: index, animated: false)
            arrive(index)
        }
        if abs(progress.value - CGFloat(index)) < 0.002 { arrive(index) }
        return true
    }

    private func arrive(_ index: Int) {
        guard progress.turning == index else { return }
        arrival?.cancel()
        position = index
        if page != index { page = index }
        progress.turning = nil
        progress.swiping = false
        snowPage = index
        if horizontal == nil { progress.drag = nil }
        mounted.formUnion([max(0, index - 1), index, min(items.count - 1, index + 1)])
    }

    private func stopTurning() {
        arrival?.cancel()
        if progress.turning != nil { progress.turning = nil }
    }

    private func stack(_ index: Int) -> some View {
        NavigationStack {
            StablePage(index: index, content: content)
                .equatable()
                // The dock's height goes to UIKit: a SwiftUI `safeAreaInset` on a NavigationStack does not reach
                // the pages inside it, so their last rows stayed under the mini player (F2).
                .background(BarMargins(dock: barHeight > 0 ? barHeight + PD.gap : 0, active: page == index))
                .phoneSurface(root: true)
                .musicDestinations()
                .modifier(CreditPush(active: page == index))
                .onAppear { pushed.remove(index) }
                .onDisappear { pushed.insert(index) }
        }
        .id(resets[index, default: 0])
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                Button { tap(index) } label: {
                    PagerLabel(progress: progress, index: index, title: items[index].title,
                               symbol: items[index].symbol, tint: palette.tint)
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
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        // The capsule follows the finger along the bar; the page turns once it is let go, so that pages passed
        // on the way are neither built nor drawn.
        .simultaneousGesture(drag)
        .onChange(of: touching) { _, now in
            // After `onEnded`, which has cleared `horizontal` when the drag finished normally.
            if !now { DispatchQueue.main.async { cancelDrag() } }
        }
        // The highlight follows the finger.
        .background(alignment: .leading) {
            PagerHighlight(progress: progress, count: items.count, color: palette.tint)
                .allowsHitTesting(false)
        }
        .padding(4) // optical: highlight inside the capsule
        .phoneGlass(radius: (PD.rowArt + 8) / 2, interactive: true)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if horizontal == nil { horizontal = abs(value.translation.width) > abs(value.translation.height) }
                guard horizontal == true else { return }
                let position = PagerDrag.position(x: value.location.x, width: barWidth, count: items.count)
                let near = Int(position.rounded())
                if reduceMotion {
                    progress.drag = CGFloat(near)
                } else {
                    progress.drag = position
                    if !progress.lifted { withAnimation(PM.quick) { progress.lifted = true } }
                }
                if hovered != near { hovered = near }
            }
            .onEnded { value in
                defer { horizontal = nil }
                guard horizontal == true, let target = hovered else { return }
                // Lifted well above the bar: the person changed their mind.
                let chosen = value.location.y < -60 ? page : target
                withAnimation(PM.standard) {
                    progress.drag = CGFloat(chosen)
                    progress.lifted = false
                    hovered = nil
                    if chosen != page { tap(chosen) }
                }
                // Already there: the pages will not move, so the scroll has to take the capsule back now.
                if abs(progress.value - CGFloat(chosen)) < 0.01 { progress.drag = nil }
            }
    }

    /// Puts the capsule back on the open tab after a drag that did not finish.
    private func cancelDrag() {
        guard horizontal != nil else { return }
        horizontal = nil
        hovered = nil
        progress.lifted = false
        progress.drag = nil
    }

    private func tap(_ index: Int) {
        // While the pages glide, the tab they are going to counts as the chosen one.
        if index == progress.turning ?? page {
            // A second tap on the open tab returns to its first page.
            if progress.turning == nil, pushed.contains(index) { resets[index, default: 0] += 1; pushed.remove(index) }
        } else {
            mounted.insert(index)
            // Arranging Home holds the tabs still.
            if homeEdit.active || !turn(to: index) { page = index }
        }
    }
}

/// A tab's root is built once and then follows only its own state. Without this every end of a swipe changed
/// the tab in `RootView`, and all three pages were computed again while the pages were still landing.
private struct StablePage<Content: View>: View, Equatable {
    let index: Int
    let content: (Int) -> Content

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.index == rhs.index }

    var body: some View { content(index) }
}

@available(iOS 18.0, *)
@Observable final class PagerProgress {
    /// Pages scrolled from the first one: 0 on the first tab, 1.5 halfway between the second and the third.
    var value: CGFloat = 0
    /// The tab mostly on screen. Kept apart from `value`: the system bar reads only this, so it is not redrawn
    /// on every frame of a swipe.
    var under = 0
    /// The tab a tap is turning the pages to, until they get there.
    var turning: Int?
    /// Where a finger on the bar holds the highlight, in tabs.
    var drag: CGFloat?
    var lifted = false
    /// True while the pages move under a finger (and until they settle).
    var swiping = false
    /// A finger is on the pages.
    @ObservationIgnored var finger = false
    /// Waits to see whether pages left between two tabs stay there.
    @ObservationIgnored var rest: Task<Void, Never>?
    @ObservationIgnored var watch: PagerRest?
    @ObservationIgnored var deadline = ContinuousClock.now
}

struct PagerRest: Equatable {
    let nearest: Int
    let finger: Bool
    var delay: Duration { .seconds(finger ? 4 : 2) }
}

enum PagerDrag {
    /// The tab the pages should finish at when they stand at `value` tabs; nil on a whole tab. Past the ends
    /// (the bounce) is the system's own business.
    static func unfinished(_ value: CGFloat, count: Int) -> Int? {
        guard count > 0, value > 0, value < CGFloat(count - 1), abs(value - value.rounded()) > 0.01 else { return nil }
        return Int(value.rounded())
    }

    /// The place of a finger on the bar in tabs: 0 is the middle of the first one.
    static func position(x: CGFloat, width: CGFloat, count: Int) -> CGFloat {
        guard width > 0, count > 0 else { return 0 }
        return min(CGFloat(count - 1), max(0, x / (width / CGFloat(count)) - 0.5))
    }
}

/// A tab's caption takes its colour from how far the capsule is over it, not from the open page.
@available(iOS 18.0, *)
private struct PagerLabel: View {
    let progress: PagerProgress
    let index: Int
    let title: String
    let symbol: String
    let tint: Color

    var body: some View {
        let share = max(0, 1 - abs((progress.drag ?? progress.value) - CGFloat(index)))
        ZStack {
            face.foregroundStyle(Color.primary).opacity(1 - share)
            face.foregroundStyle(tint).opacity(share).accessibilityHidden(true)
        }
    }

    private var face: some View {
        VStack(spacing: 2) { // optical: icon over its caption
            Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

@available(iOS 18.0, *)
private struct PagerHighlight: View {
    let progress: PagerProgress
    let count: Int
    let color: Color
    @Environment(\.accessibilityReduceTransparency) private var solid

    /// A glass lens over the chosen tab, tinted, that follows the finger and the swipe (F37).
    @ViewBuilder private var lens: some View {
        if #available(iOS 26.0, *), !solid {
            Color.clear.glassEffect(.regular.tint(color.opacity(0.28)).interactive(), in: Capsule())
        } else {
            Capsule().fill(color.opacity(0.22))
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width / CGFloat(max(1, count))
            lens
                .frame(width: width)
                .scaleEffect(progress.lifted ? 1.12 : 1)
                .offset(x: min(CGFloat(count - 1), max(0, progress.drag ?? progress.value)) * width)
        }
    }
}

/// The open tab takes the album or artist page the player asked for.
@available(iOS 18.0, *)
private struct CreditPush: ViewModifier {
    let active: Bool
    @ObservedObject private var router = PlayerRouter.shared

    func body(content: Content) -> some View {
        content
            .navigationDestination(item: Binding(get: { active ? router.credit : nil },
                                                 set: { if active { router.credit = $0 } })) { credit in
                PlayerCreditPage(credit: credit, pushed: true).phoneSurface().phoneBack()
            }
    }
}

/// The system bar's lens goes over to the next tab halfway through a swipe, not when the pages stop (F37). A tap
/// moves the pages too, and there the chosen tab stays put.
@available(iOS 26.0, *)
/// The system's tab view with empty tabs, standing over the pages at the bottom: its glass bar, the lens with its
/// drag and the accessory's capsule are the ones of «Класична навігація», while the pages still swipe under them.
@available(iOS 26.0, *)
private struct SystemDock<Accessory: View>: View {
    /// What the accessory and the gap under it take above the bar.
    static var accessoryRoom: CGFloat { 56 }

    let progress: PagerProgress
    let page: Int
    let items: [(title: String, symbol: String)]
    let tint: Color
    let song: Bool
    let select: (Int) -> Void
    let accessory: Accessory

    var body: some View {
        if #available(iOS 26.1, *) {
            tabs.tabViewBottomAccessory(isEnabled: song) { accessory }
        } else {
            tabs.tabViewBottomAccessory { if song { accessory } }
        }
    }

    private var tabs: some View {
        TabView(selection: Binding(get: { progress.turning ?? (progress.swiping ? progress.under : page) }, set: { select($0) })) {
            ForEach(items.indices, id: \.self) { index in
                Color.clear
                    .background(ClearAbove())
                    .tabItem { Label(items[index].title, systemImage: items[index].symbol) }
                    .tag(index)
            }
        }
        .tint(tint)
        .tabBarMinimizeBehavior(.never)
    }
}

/// The tab view paints its empty pages; everything from here up to its controller is made clear so that the
/// app's pages are seen behind the glass.
private struct ClearAbove: UIViewRepresentable {
    final class Probe: UIView {
        override func didMoveToWindow() { super.didMoveToWindow(); clear() }
        override func layoutSubviews() { super.layoutSubviews(); clear() }

        private func clear() {
            var view = superview
            for _ in 0..<12 {
                guard let current = view, !(current is UIWindow) else { return }
                if current.backgroundColor != .clear { current.backgroundColor = .clear }
                if current.next is UITabBarController { return }
                view = current.superview
            }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {}
}

enum PhoneWindow {
    /// The home indicator's area of the key window, whatever the view asking for it has been laid over.
    @MainActor static var bottomInset: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 0
    }
}

/// Inside the paging strip the navigation bar gets no side margin, and large titles sat on the screen's edge.
/// The same probe keeps every page of the stack clear of the dock (mini player and tab bar): the navigation
/// controller's extra safe area reaches the root, pushed pages and their scroll views alike.
private struct BarMargins: UIViewControllerRepresentable {
    var dock: CGFloat
    var active: Bool

    final class Probe: UIViewController {
        var dock: CGFloat = 0

        override func didMove(toParent parent: UIViewController?) { super.didMove(toParent: parent); apply() }
        override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); apply() }
        override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); apply() }
        override func viewSafeAreaInsetsDidChange() { super.viewSafeAreaInsetsDidChange(); apply() }

        func apply() {
            guard let navigation = navigationController else { return }
            let bar = navigation.navigationBar
            bar.preservesSuperviewLayoutMargins = true
            bar.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0,
                                                                   trailing: 16) // the system’s own
            guard let window = navigation.view.window, dock > 0 else { return }
            // The pages ignore the safe area, so whatever the stack does not get from the screen is added here.
            let inherited = navigation.view.safeAreaInsets.bottom - navigation.additionalSafeAreaInsets.bottom
            let wanted = max(0, dock + window.safeAreaInsets.bottom - max(0, inherited))
            if abs(navigation.additionalSafeAreaInsets.bottom - wanted) > 0.5 {
                navigation.additionalSafeAreaInsets.bottom = wanted
            }
        }
    }

    func makeUIViewController(context: Context) -> Probe {
        let probe = Probe()
        probe.view.isUserInteractionEnabled = false
        probe.view.backgroundColor = .clear
        return probe
    }

    func updateUIViewController(_ controller: Probe, context: Context) {
        controller.dock = dock
        // Also when the tab comes into view: an off-screen page may have had different safe areas.
        _ = active
        DispatchQueue.main.async { [weak controller] in controller?.apply() }
    }
}
