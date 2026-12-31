import SwiftUI
import CoreImage
import PhotosUI
import ImageIO

struct PhonePalette: DynamicProperty {
    @AppStorage("phone.hue") var hue = 0.976
    @AppStorage("phone.ambient") var ambient = true
    @AppStorage("phone.compact") var compact = false
    @AppStorage("phone.dense") var dense = false
    @AppStorage("phone.monochrome") var mono = false
    @AppStorage("phone.scale") var scale = 0
    @AppStorage("phone.glass") var glass = true
    /// The one glass setting: 0 is «Прозорість 100 %», the default, and nothing of ours lies on the glass.
    @AppStorage("phone.opacity") var opacity = 0.0
    @AppStorage("phone.gradient") var gradient = true
    @AppStorage("phone.blur") var blur = 10.0
    /// The chosen theme; with `auto` it is the night one and `themeDayID` the day one (F12).
    @AppStorage("phone.themeID") var themeID = "shovk"
    @AppStorage("phone.themeDayID") var themeDayID = "perly"
    @AppStorage("phone.themeAuto") var auto = false
    @AppStorage("phone.themeSaturation") var saturation = 0.0
    @AppStorage("phone.themeContrast") var contrastLevel = 0.0
    @Environment(\.colorScheme) private var scheme

    /// The theme on screen, with both sliders applied.
    var current: PhoneTheme {
        let chosen = auto && scheme == .light ? PhoneTheme.find(themeDayID) ?? .day : PhoneTheme.find(themeID) ?? .night
        return chosen.tuned(saturation: saturation, contrast: contrastLevel)
    }
    /// nil follows the system: only when one theme is for the day and one for the night.
    var mode: ColorScheme? { auto ? nil : current.dark ? .dark : .light }
    var dark: Bool { current.dark }
    var ink: Color { Color(red: 0.073, green: 0.063, blue: 0.106) }
    var tint: Color { Color(rgb: current.accent) }
    /// A switch's track: a near-white accent of a dark theme would swallow the white knob.
    var switchTint: Color {
        let c = current.accent
        let light = (0.2126 * Double((c >> 16) & 255) + 0.7152 * Double((c >> 8) & 255) + 0.0722 * Double(c & 255)) / 255
        return current.dark && light > 0.7 ? tint.opacity(0.55) : tint
    }
    var bright: Color { tint }
    var glow: Color { tint.turned(-10) }
    var base: Color { Color(rgb: current.bg) }

    /// How much of the app's own frosting is on: nothing at 100 % transparency, all of it from 66 % down
    /// (the old default), so readability aids come back as the person thickens the glass.
    var frost: Double { min(1, max(0, opacity / 0.34)) }

    /// The theme's colour under system glass; `minimum` keeps text crisp on cards (F16-G) unless the person
    /// asked for clear glass.
    func glassTint(minimum: Double) -> Color {
        let theme = current
        let alpha = max(opacity * 0.6, minimum * frost)
        guard theme.dark else { return Color(rgb: theme.glass).opacity(alpha) }
        func mix(_ shift: UInt32) -> Double {
            let top = Double((theme.glass >> shift) & 255) / 255, bottom = Double((theme.bg >> shift) & 255) / 255
            return top * theme.glassAlpha + bottom * (1 - theme.glassAlpha)
        }
        return Color(red: mix(16), green: mix(8), blue: mix(0)).opacity(alpha)
    }

    /// The one glass of the app: the clearest the system has, turning into its regular, tinted glass past the
    /// middle of the slider.
    @available(iOS 26.0, *)
    func liquid(minimum: Double = 0) -> Glass {
        let glass: Glass = opacity > 0.5 ? .regular : .clear
        return max(opacity, minimum * frost) > 0.01 ? glass.tint(glassTint(minimum: minimum)) : glass
    }
}

@MainActor
final class PhoneWallpaper: ObservableObject {
    static let shared = PhoneWallpaper()
    private let file = Storage.root.appendingPathComponent("wallpaper.jpg")
    @Published private(set) var image: UIImage?
    /// The wallpaper blurred once, so the backdrop does not blur the full screen on every frame.
    @Published private(set) var blurred: UIImage?
    private init() { image = UIImage(contentsOfFile: file.path) }

    func rebuild(radius: Double) {
        guard let image else { blurred = nil; return }
        Task.detached(priority: .utility) {
            let side: CGFloat = 400
            let scale = side / max(image.size.width, image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let small = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let input = CIImage(image: small) else { return }
            let filter = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: input.clampedToExtent(),
                                                                      kCIInputRadiusKey: radius * scale])
            guard let output = filter?.outputImage?.cropped(to: input.extent),
                  let cg = CIContext().createCGImage(output, from: input.extent) else { return }
            let result = UIImage(cgImage: cg)
            await MainActor.run { self.blurred = result }
        }
    }

    func replace(_ data: Data?) throws {
        guard let data else {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            image = nil
            return
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600]
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
              let result = UIImage(cgImage: thumb).jpegData(compressionQuality: 0.84) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try Storage.write(result, to: file)
        image = UIImage(cgImage: thumb)
        blurred = nil
        rebuild(radius: (UserDefaults.standard.object(forKey: "phone.blur") as? Double) ?? 10)
    }
}

struct PhoneBackdrop: View {
    @ObservedObject private var wallpaper = PhoneWallpaper.shared
    @Environment(\.phoneLimited) private var limited
    @Environment(\.accessibilityReduceTransparency) private var solid
    var palette = PhonePalette()
    /// The picture stands still on the screen while a page slides over it, so two pages side by side have no seam (F12).
    var body: some View {
        Color.clear
            // Stays with the page: while a page is dragged back the still picture above can fall short of it,
            // and the window's black showed through.
            .background(palette.base)
            .overlay {
                layers.visualEffect { content, proxy in content.offset(x: -proxy.frame(in: .global).minX) }
            }
            // Snow lies over the theme's colour and under everything else (S1).
            .overlay { SnowLayer() }
            .clipped()
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }

    private var layers: some View {
        ZStack {
            palette.base
                .task(id: palette.blur) { wallpaper.rebuild(radius: palette.blur) }
            // A warm phone takes only the picture blurred once, never the live blur below.
            if !solid, let image = limited ? wallpaper.blurred : wallpaper.blurred ?? wallpaper.image {
                GeometryReader { geo in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: wallpaper.blurred == nil ? palette.blur : 0).opacity(palette.dark ? 0.35 : 0.10).clipped()
                }
            }
            // Still gradients: they stay on a warm phone too.
            if !solid && palette.gradient {
                ThemeGlows(glows: palette.current.glows)
            }
        }
    }
}

/// The theme's soft lights: still pictures, drawn once per change.
struct ThemeGlows: View {
    let glows: [PhoneGlow]
    var body: some View {
        GeometryReader { geo in
            ForEach(glows.indices, id: \.self) { i in
                let glow = glows[i]
                EllipticalGradient(colors: [Color(rgb: glow.color).opacity(glow.alpha), Color(rgb: glow.color).opacity(0)],
                                   center: .center, startRadiusFraction: 0, endRadiusFraction: 0.35)
                    .frame(width: geo.size.width * glow.rx * 2, height: geo.size.height * glow.ry * 2)
                    .position(x: geo.size.width * glow.x, y: geo.size.height * glow.y)
            }
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

private struct PhoneGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.phoneLimited) private var limited
    var palette = PhonePalette()
    let radius: CGFloat
    /// Only for tappable controls: cards and rows stay static glass.
    var interactive = false
    /// The theme colour under the glass, where rows scroll behind it and must not be read through (F1).
    var backing = false
    /// The least theme (dark) or white (light) tint under the glass, where text must stay crisp (F16-G).
    var minTint = 0.0

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if backing {
            surface(content, shape: shape).background(palette.base.opacity(0.55 * palette.frost), in: shape)
        } else {
            surface(content, shape: shape)
        }
    }

    @ViewBuilder private func surface(_ content: Content, shape: RoundedRectangle) -> some View {
        if solid || contrast == .increased {
            content.background(PhoneCardFill(radius: radius))
                .background(palette.base.opacity(0.96), in: shape)
        } else if !palette.glass {
            content.background(PhoneCardFill(radius: radius))
        } else if #available(iOS 26.0, *) {
            let glass = palette.liquid(minimum: minTint)
            content.glassEffect(limited || reduceMotion || !interactive ? glass : glass.interactive(), in: shape)
        } else if palette.dark {
            content.background(palette.base.opacity(max(palette.opacity, minTint * palette.frost)), in: shape)
                .background(.ultraThinMaterial, in: shape)
        } else {
            content.background(Color.white.opacity(minTint > 0 ? 0.6 * palette.frost : 0), in: shape)
                .background(.ultraThinMaterial, in: shape)
        }
    }
}

extension View {
    func phoneGlass(radius: CGFloat, interactive: Bool = false, backing: Bool = false, minTint: Double = 0) -> some View {
        modifier(PhoneGlass(radius: radius, interactive: interactive, backing: backing, minTint: minTint))
    }

    /// `root` is a tab's first page: its title stands in the bar, which has no backing and no line there,
    /// only the soft fade over rows that scroll under it (IMG_0981).
    @ViewBuilder func phoneSurface(root: Bool = false) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            if #available(iOS 26.0, *), root {
                scrollContentBackground(.hidden).background { PhoneBackdrop() }
                    .listSectionSpacing(PD.section)
                    .scrollEdgeEffectStyle(.soft, for: .all)
                    .toolbarBackground(.hidden, for: .navigationBar)
                    .modifier(PhoneHeaderBlur())
            } else if #available(iOS 26.0, *) {
                // No material under the bar: it was a greyer slab with a hard edge. Rows fade into the theme, as on Home.
                scrollContentBackground(.hidden).background { PhoneBackdrop() }
                    .listSectionSpacing(PD.section).phoneSoftEdges()
                    .toolbarBackground(.hidden, for: .navigationBar)
            } else {
                scrollContentBackground(.hidden).background { PhoneBackdrop() }
                    .listSectionSpacing(PD.section)
                    .toolbarBackground(.regularMaterial, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
            }
        } else { self }
    }
}

/// The blur under a tab's title and its buttons: one material, at full strength under the whole bar, then fading out
/// (IMG_1264). The system's soft edge was too weak there; it is switched off, so that only one live blur is drawn.
@available(iOS 26.0, *)
private struct PhoneHeaderBlur: ViewModifier {
    /// How far below the bar the blur takes to disappear.
    private static let fade: CGFloat = 28
    /// Home's edit mode has its own bar with its own backing.
    @ObservedObject private var editing = HomeEditRequest.shared
    @State private var scrolled = false

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectHidden(true, for: .top)
            // At rest nothing lies under the bar, and a material there would read as a band of its own.
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 4 } action: { _, now in
                scrolled = now
            }
            .overlay(alignment: .top) {
                GeometryReader { page in
                    let bar = page.safeAreaInsets.top
                    Rectangle().fill(.ultraThinMaterial)
                        .mask {
                            VStack(spacing: 0) {
                                Color.black.frame(height: bar)
                                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            }
                        }
                        .frame(height: bar + Self.fade)
                        .offset(y: -bar)
                }
                .opacity(scrolled && !editing.active ? 1 : 0)
                .animation(PM.quick, value: scrolled)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }
}

struct PhoneSettings: View {
    var palette = PhonePalette()
    @ObservedObject private var wallpaper = PhoneWallpaper.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var photo: PhotosPickerItem?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PD.gap) {
                ThemeStrip(dark: true)
                ThemeStrip(dark: false)
                tuning
                switches
                Text(T("Стиль інтерфейсу")).font(.headline).padding(.top, PD.tight)
                if #available(iOS 26.0, *), palette.glass {
                    GlassEffectContainer(spacing: PD.tight) { styleOptions }
                } else { styleOptions }
                extras
            }.padding(PD.margin)
        }
        .phoneSurface()
        .navigationTitle(T("Теми й кольори")).phonePageTitle()
        .animation(reduceMotion ? nil : PM.quick, value: palette.dense)
        .sensoryFeedback(.selection, trigger: palette.themeID + palette.themeDayID) { _, _ in Haptics.on }
        .task(id: photo) {
            guard let photo else { return }
            do {
                guard let data = try await photo.loadTransferable(type: Data.self), !Task.isCancelled else { return }
                try wallpaper.replace(data)
            } catch { self.error = error.userMessage }
            self.photo = nil
        }
    }

    private var tuning: some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            slider(T("Насиченість"), palette.$saturation)
            slider(T("Контраст"), palette.$contrastLevel)
            Button(T("Як було")) {
                withAnimation(reduceMotion ? nil : PM.standard) { palette.saturation = 0; palette.contrastLevel = 0 }
            }
            .disabled(palette.saturation == 0 && palette.contrastLevel == 0)
            .frame(minHeight: PD.hit)
        }
        .padding(16)
        .phoneGlass(radius: PD.panelRadius, minTint: 0.4)
    }

    private func slider(_ title: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.body)
            Slider(value: value, in: -1...1, step: 0.1)
                .tint(palette.tint)
                // The middle mark is the theme as it was drawn.
                .background { Capsule().fill(palette.secondaryText).frame(width: 2, height: 14) }
                .accessibilityLabel(title)
        }
    }

    private var switches: some View {
        VStack(spacing: 0) {
            PhoneToggleRow(title: T("Світла вдень, темна вночі"), isOn: Binding(get: { palette.auto }, set: { on in
                // The day theme must be a light one and the night theme a dark one.
                if on, let chosen = PhoneTheme.find(palette.themeID), !chosen.dark {
                    palette.themeDayID = chosen.id
                    palette.themeID = PhoneTheme.night.id
                }
                palette.auto = on
            }))
            PhoneDivider()
            PhoneToggleRow(title: T("Колір плеєра від обкладинки"), isOn: palette.$ambient)
                // The colours come at once, not with the next song.
                .onChange(of: palette.ambient) { _, on in
                    if on {
                        CoverLight.shared.follow(PlayerController.shared?.current, base: palette.current.bg,
                                                 dark: palette.dark)
                    }
                }
        }
        .phoneGlass(radius: PD.panelRadius, minTint: 0.4)
    }

    private var extras: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label(T("Вибрати зображення"), systemImage: "photo")
                }.buttonStyle(.pmSecondary)
                Spacer()
                Button(role: .destructive) { resetImage() } label: { Image(systemName: "trash") }
                    .accessibilityLabel(T("Видалити"))
                    .phoneReveal(wallpaper.image != nil)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
            if wallpaper.image != nil {
                Text(T("Розмиття: {0}", Int(palette.blur))).font(.footnote)
                    .contentTransition(.numericText()).animation(PM.quick, value: Int(palette.blur))
                Slider(value: palette.$blur, in: 0...38)
                    .accessibilityLabel(T("Розмиття"))
            }
            Toggle("Liquid Glass", isOn: palette.$glass).tint(palette.switchTint)
            if palette.glass {
                LabeledContent(T("Прозорість"), value: "\(Int((1 - palette.opacity) * 100))%")
                Slider(value: Binding(get: { 1 - palette.opacity }, set: { palette.opacity = 1 - $0 }), in: 0...1)
                    .accessibilityLabel(T("Прозорість"))
            }
            Toggle(T("Градієнт фону"), isOn: palette.$gradient).tint(palette.switchTint)
            Toggle(T("Компактний мініплеєр"), isOn: palette.$compact).tint(palette.switchTint)
            Text(T("Розмір тексту")).font(.headline)
            Picker(T("Розмір тексту"), selection: palette.$scale) {
                Text("A−").tag(-1)
                Text(T("Як у системі")).tag(0)
                Text("A+").tag(1)
            }.pickerStyle(.segmented)
            Button(T("Скинути оформлення"), action: resetStyle).buttonStyle(.pmSecondary)
        }.padding(16).background(.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: PD.cardRadius))
    }

    private func resetStyle() {
        palette.mono = false
        palette.dense = false
        palette.scale = 0
        palette.glass = true
        palette.ambient = true
        palette.compact = false
        palette.opacity = 0
        palette.gradient = true
        palette.blur = 10
        palette.auto = false
        palette.themeID = PhoneTheme.night.id
        palette.themeDayID = PhoneTheme.day.id
        palette.saturation = 0
        palette.contrastLevel = 0
        resetImage()
    }

    private func resetImage() {
        do { try wallpaper.replace(nil) } catch { self.error = error.userMessage }
    }

    private var styleOptions: some View {
        HStack(spacing: 12) {
            option(true, T("Як YouTube Music"), "rectangle.grid.2x2.fill")
            option(false, T("Мінімалістичний"), "rectangle.stack.fill")
        }
    }

    private func option(_ dense: Bool, _ title: String, _ icon: String) -> some View {
        Button { palette.dense = dense } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon).font(.title2).foregroundStyle(palette.tint)
                Text(title).font(.subheadline.bold()).lineLimit(2).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 75, alignment: .leading)
            .padding(12).phoneGlass(radius: PD.heroRadius)
            .overlay { RoundedRectangle(cornerRadius: PD.heroRadius).stroke(palette.dense == dense ? Color.primary : .clear, lineWidth: 2) }
        }.buttonStyle(.plain).accessibilityAddTraits(palette.dense == dense ? .isSelected : [])
    }
}
/// One strip of themes that scrolls sideways; it opens on the chosen one.
struct ThemeStrip: View {
    let dark: Bool
    var palette = PhonePalette()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: String?

    init(dark: Bool) { self.dark = dark }

    private var chosen: String {
        if palette.auto { return dark ? palette.themeID : palette.themeDayID }
        return palette.themeID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PD.tight) {
            Text(dark ? T("Темні") : T("Світлі")).font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: PD.gap) {
                    ForEach(PhoneTheme.all.filter { $0.dark == dark }) { theme in
                        card(theme.tuned(saturation: palette.saturation, contrast: palette.contrastLevel))
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 3)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $position)
            .contentMargins(.horizontal, PD.margin, for: .scrollContent)
            .padding(.horizontal, -PD.margin)
        }
        .onAppear { position = chosen }
    }

    private func card(_ theme: PhoneTheme) -> some View {
        let selected = theme.id == chosen
        let accent = Color(rgb: theme.accent), ink = Color(rgb: theme.text)
        let plate = Color(rgb: theme.glass).opacity(theme.glassAlpha)
        return Button {
            withAnimation(reduceMotion ? nil : PM.standard) {
                if palette.auto && !theme.dark { palette.themeDayID = theme.id } else { palette.themeID = theme.id }
            }
        } label: {
            VStack(spacing: PD.tight) {
                VStack(alignment: .leading, spacing: 8) { // optical: a small picture of Home
                    Capsule().fill(ink).frame(width: 46, height: 7)
                    ForEach(0..<2, id: \.self) { _ in
                        HStack(spacing: 6) { // optical: two tiles
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(plate).frame(height: 30)
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(plate).frame(height: 30)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 6) { // optical: the mini player
                        Circle().fill(accent).frame(width: 16, height: 16)
                        Capsule().fill(ink.opacity(0.7)).frame(height: 5)
                    }
                    .padding(6)
                    .background(plate, in: Capsule())
                }
                .padding(10)
                .frame(width: 112, height: 196)
                .background {
                    ZStack {
                        Color(rgb: theme.bg)
                        ThemeGlows(glows: theme.glows)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(selected ? accent : palette.cardStroke, lineWidth: selected ? 2.5 : 0.5)
                }
                .overlay(alignment: .topTrailing) {
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(accent).padding(8) }
                }
                Text(theme.name).font(.footnote.weight(.semibold)).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.center).frame(width: 112)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A record cut from concentric grooves, with a different label for each local track.
struct RecordArt: View {
    let seed: String
    var palette = PhonePalette()
    var body: some View {
        let offset = seed.utf8.reduce(0) { ($0 + Int($1)) % 45 }
        let label = Color(hue: (palette.hue + Double(offset) / 360).truncatingRemainder(dividingBy: 1),
                          saturation: 0.84, brightness: 1)
        ZStack {
            Circle().fill(AngularGradient(colors: [palette.ink, .white.opacity(0.32), .black, palette.ink,
                                                    .white.opacity(0.26), .black, palette.ink], center: .center))
                .background(.black, in: Circle())
            ForEach(0..<13, id: \.self) { i in
                Circle().stroke(.white.opacity(i % 4 == 0 ? 0.19 : 0.08), lineWidth: 0.7)
                    .scaleEffect(0.49 + CGFloat(i) * 0.04)
            }
            Circle().fill(LinearGradient(colors: [label, palette.glow], startPoint: .top, endPoint: .bottom))
                .scaleEffect(0.455)
            Circle().stroke(.white.opacity(0.5), lineWidth: 1).scaleEffect(0.38)
            Circle().fill(palette.ink).scaleEffect(0.067)
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

struct PhonePower: ViewModifier {
    @AppStorage("phone.eco") private var forced = false
    @State private var limited = PhonePolicy.energySaving
    @Environment(\.accessibilityReduceMotion) private var reduced

    private func update() {
        limited = PhonePolicy.energySaving
        // Not observed: this modifier wraps whole screens, and the player publishes four times a second.
        PlayerController.shared?.powerChanged()
    }

    /// Heat, battery, network and «Енергозбереження» never stop motion (F33): they only simplify the costly
    /// layers. «Зменшення руху» keeps every change animated, as a short fade-like ease without springs.
    static func adjust(_ transaction: inout Transaction, reduced: Bool) {
        if reduced, transaction.animation != nil { transaction.animation = PM.reduced }
    }

    func body(content: Content) -> some View {
        content.transaction { [reduced] t in Self.adjust(&t, reduced: reduced) }
        .environment(\.phoneLimited, limited || forced)
        .onReceive(NotificationCenter.default.publisher(for: PhoneResources.changed)) { _ in update() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            CoverMemory.clear()
            PlayerController.shared?.clearPreloading()
        }
        // Decoded pictures are kept in the background: dropping them made every return decode and fade them anew.
        // The cache is bounded and gives memory back by itself (and on the warning above).
        .onChange(of: forced) { _, _ in update() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in update() }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in update() }
    }
}

private struct LimitedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var phoneLimited: Bool {
        get { self[LimitedKey.self] }
        set { self[LimitedKey.self] = newValue }
    }
}
