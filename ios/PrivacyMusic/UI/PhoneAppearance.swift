import SwiftUI
import CoreImage
import PhotosUI
import ImageIO

struct PhonePalette: DynamicProperty {
    @AppStorage("phone.theme") var theme = 2
    @AppStorage("phone.hue") var hue = 0.976
    @AppStorage("phone.ambient") var ambient = true
    @AppStorage("phone.compact") var compact = false
    @AppStorage("phone.dense") var dense = false
    @AppStorage("phone.paper") var paper = 4
    @AppStorage("phone.monochrome") var mono = false
    @AppStorage("phone.scale") var scale = 0
    @AppStorage("phone.glass") var glass = true
    @AppStorage("phone.opacity") var opacity = 0.34
    @AppStorage("phone.intensity") var intensity = 0.76
    @AppStorage("phone.gradient") var gradient = true
    @AppStorage("phone.blur") var blur = 10.0
    /// Empty until the person picks one: then the older paper/hue pair still rules (AP2).
    @AppStorage("phone.themeID") var themeID = ""
    /// "theme" = the theme's own accent; empty = the older hue.
    @AppStorage("phone.accentID") var accentID = ""
    @Environment(\.colorScheme) private var scheme

    var mode: ColorScheme? { theme == 1 ? .light : theme == 2 ? .dark : nil }
    var dark: Bool { (mode ?? scheme) == .dark }
    var ink: Color { Color(red: 0.073, green: 0.063, blue: 0.106) }
    /// The chosen deep accent; nil keeps the older hue.
    var accent: PhoneAccent? {
        if accentID == "theme" { return PhoneTheme.find(themeID).flatMap { PhoneAccent.find($0.accent) } }
        return PhoneAccent.find(accentID)
    }
    var bright: Color {
        if let accent { return Color(rgb: accent.dark) }
        return mono ? .primary : Color(hue: hue, saturation: 0.73, brightness: 1)
    }
    var glow: Color {
        if accent != nil { return bright.turned(-10) }
        return Color(hue: (hue + 0.88).truncatingRemainder(dividingBy: 1), saturation: 0.78, brightness: 0.87)
    }
    var tint: Color {
        if let accent { return Color(rgb: dark ? accent.dark : accent.light) }
        return ownTint
    }
    /// The accent made from the older hue and intensity.
    var ownTint: Color {
        if mono { return dark ? .white : .black }
        return Color(hue: hue, saturation: dark ? intensity : min(1, intensity + 0.16), brightness: dark ? 1 : (0.12...0.52).contains(hue) ? 0.43 : 0.73)
    }
    static let swatches = [0x000000, 0x141416, 0x091326, 0x0c201b, 0x1d0c15, 0x1b132d,
        0x071f29, 0x23160e, 0x1e2334, 0x241429, 0x211e11, 0x141d23,
        0x24121a, 0x10172e, 0x14251c, 0x281c1b, 0x161724, 0x131c20]
    static let names = ["OLED","Graphite","Midnight","Forest","Wine","Violet",
        "Lagoon","Cacao","Dusk","Orchid","Olive","Storm","Cherry","Iris","Moss","Clay","Ash","Fjord"]
    func paperColor(_ n: Int) -> Color {
        let v = Self.swatches.indices.contains(n) ? Self.swatches[n] : Self.swatches[4]
        let f = dark ? 1.0 : 0.10
        let w = dark ? 0.0 : 0.955
        func c(_ b: Int) -> Double { min(1, w + f * Double(b & 255) / 255) }
        return Color(red: c(v >> 16), green: c(v >> 8), blue: c(v))
    }
    var base: Color {
        if let theme = PhoneTheme.find(themeID) { return Color(rgb: dark ? theme.dark : theme.light) }
        return paperColor(paper)
    }
    /// Whether the backdrop is pure black or white, where a gradient would only dirty it.
    var plainBackdrop: Bool { themeID.isEmpty ? paper == 0 : themeID == "oled" }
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
            .overlay {
                layers.visualEffect { content, proxy in content.offset(x: -proxy.frame(in: .global).minX) }
            }
            .clipped()
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }

    private var layers: some View {
        ZStack {
            palette.base
                .task(id: palette.blur) { wallpaper.rebuild(radius: palette.blur) }
            if !solid, !limited, let image = wallpaper.blurred ?? wallpaper.image {
                GeometryReader { geo in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: wallpaper.blurred == nil ? palette.blur : 0).opacity(palette.dark ? 0.35 : 0.10).clipped()
                }
            }
            if !palette.plainBackdrop && !solid && !limited && palette.gradient {
                RadialGradient(colors: [palette.bright.opacity(palette.dark ? 0.12 : 0.07), .clear], center: .topTrailing,
                               startRadius: 0, endRadius: 390)
            }
        }
    }
}

private struct PhoneGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.phoneLimited) private var limited
    @Environment(\.phoneHot) private var hot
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
            surface(content, shape: shape).background(palette.base.opacity(0.55), in: shape)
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
        } else if hot {
            // A warm phone gets the system's cheap blur, not a see-through film (F37).
            content.background(palette.base.opacity(0.25), in: shape)
                .background(.ultraThinMaterial, in: shape)
        } else if #available(iOS 26.0, *) {
            let glass = palette.dark ? Glass.regular.tint(palette.base.opacity(max(palette.opacity * 0.4, minTint)))
                : minTint > 0 ? Glass.regular.tint(Color.white.opacity(0.6)) : Glass.regular
            content.glassEffect(limited || reduceMotion || !interactive ? glass : glass.interactive(), in: shape)
        } else if palette.dark {
            content.background(palette.base.opacity(max(palette.opacity, minTint)), in: shape)
                .background(.thinMaterial, in: shape)
        } else {
            content.background(Color.white.opacity(minTint > 0 ? 0.6 : 0), in: shape)
                .background(.regularMaterial, in: shape)
        }
    }
}

private struct HotKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var phoneHot: Bool {
        get { self[HotKey.self] }
        set { self[HotKey.self] = newValue }
    }
}

extension View {
    func phoneGlass(radius: CGFloat, interactive: Bool = false, backing: Bool = false, minTint: Double = 0) -> some View {
        modifier(PhoneGlass(radius: radius, interactive: interactive, backing: backing, minTint: minTint))
    }

    @ViewBuilder func phoneSurface() -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            if #available(iOS 26.0, *) {
                scrollContentBackground(.hidden).background { PhoneBackdrop() }
                    .listSectionSpacing(PD.section).phoneSoftEdges()
                    // Appears only once rows reach under the bar (F7.2).
                    .toolbarBackground(.regularMaterial, for: .navigationBar)
            } else {
                scrollContentBackground(.hidden).background { PhoneBackdrop() }
                    .listSectionSpacing(PD.section)
                    .toolbarBackground(.regularMaterial, for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
            }
        } else { self }
    }
}

struct PhoneSettings: View {
    var palette = PhonePalette()
    @ObservedObject private var wallpaper = PhoneWallpaper.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @State private var photo: PhotosPickerItem?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PD.gap) {
                Text(T("Стиль інтерфейсу")).font(.headline)
                if #available(iOS 26.0, *), palette.glass {
                    GlassEffectContainer(spacing: PD.tight) { styleOptions }
                } else { styleOptions }
                preview
                Picker(T("Тема"), selection: palette.$theme) {
                    Text(T("Як у системі")).tag(0)
                    Text(T("Світла")).tag(1)
                    Text(T("Темна")).tag(2)
                }.pickerStyle(.segmented)
                themeGrid
                Text(T("Акцентний колір")).font(.headline)
                accentGrid
                extras
            }.padding(PD.margin)
        }
        .phoneSurface()
        .navigationTitle(T("Теми й кольори")).phonePageTitle()
        .animation(reduceMotion ? nil : PM.quick, value: palette.dense)
        .task(id: photo) {
            guard let photo else { return }
            do {
                guard let data = try await photo.loadTransferable(type: Data.self), !Task.isCancelled else { return }
                try wallpaper.replace(data)
            } catch { self.error = error.userMessage }
            self.photo = nil
        }
    }

    private var preview: some View {
        HStack(spacing: PD.gap) {
            RecordArt(seed: "Preview").frame(width: PD.rowArt, height: PD.rowArt)
            VStack(alignment: .leading) {
                Text(T("Назва пісні")).bold()
                Text("Privacy Music  ·  3:21").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(palette.tint)
        }
        .padding(PD.gap + PD.tight / 2)
        .phoneGlass(radius: palette.dense ? PD.heroRadius : PD.cardRadius)
    }

    private var themeGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: PD.gap), count: type >= .xLarge ? 2 : 3)
        return LazyVGrid(columns: columns, spacing: PD.gap) {
            if palette.themeID.isEmpty {
                themeCard(T("Власна"), back: palette.paperColor(palette.paper), accent: palette.ownTint, selected: true) {}
            }
            ForEach(PhoneTheme.all) { theme in
                themeCard(theme.name, back: Color(rgb: palette.dark ? theme.dark : theme.light),
                          accent: PhoneAccent.find(theme.accent).map { Color(rgb: palette.dark ? $0.dark : $0.light) } ?? .primary,
                          selected: palette.themeID == theme.id) {
                    withAnimation(reduceMotion ? nil : PM.standard) {
                        palette.themeID = theme.id
                        palette.accentID = "theme"
                        palette.mono = false
                    }
                }
            }
        }
    }

    /// A small picture of the real interface in this theme.
    private func themeCard(_ name: String, back: Color, accent: Color, selected: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: PD.tight) {
                VStack(alignment: .leading, spacing: PD.tight) {
                    HStack(spacing: PD.tight - 2) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(accent.opacity(0.5))
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(Color.primary.opacity(0.55)).frame(width: 40, height: 6)
                            Capsule().fill(Color.primary.opacity(0.28)).frame(width: 28, height: 6)
                        }
                    }
                    .padding(PD.tight - 2)
                    .background(PhoneCardFill(palette: palette, radius: PD.rowArtRadius))
                    Capsule().fill(accent).frame(width: 30, height: 12)
                }
                .frame(maxWidth: .infinity, minHeight: 80)
                .background(back, in: RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: PD.heroRadius, style: .continuous)
                        .strokeBorder(selected ? accent : palette.cardStroke, lineWidth: selected ? 2 : 0.5)
                }
                .overlay(alignment: .topTrailing) {
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(accent).padding(PD.tight - 2) }
                }
                Text(verbatim: name).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var accentGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: PD.tight), count: 6)
        return LazyVGrid(columns: columns, spacing: PD.gap) {
            if palette.accentID.isEmpty {
                swatch(AnyShapeStyle(palette.ownTint), selected: true, name: T("Власний")) {}
            }
            if !palette.themeID.isEmpty {
                let own = PhoneTheme.find(palette.themeID).flatMap { PhoneAccent.find($0.accent) }
                swatch(AnyShapeStyle(LinearGradient(stops: [
                        .init(color: Color(rgb: own?.dark ?? 0xCDD1D9), location: 0.5),
                        .init(color: Color(rgb: own?.light ?? 0x4E5562), location: 0.5)],
                        startPoint: .leading, endPoint: .trailing)),
                       selected: palette.accentID == "theme", name: T("Як у темі")) {
                    palette.accentID = "theme"
                    palette.mono = false
                }
            }
            ForEach(PhoneAccent.all) { accent in
                swatch(AnyShapeStyle(Color(rgb: palette.dark ? accent.dark : accent.light)),
                       selected: palette.accentID == accent.id, name: accent.name) {
                    palette.accentID = accent.id
                    palette.mono = false
                }
            }
        }
    }

    private func swatch(_ fill: AnyShapeStyle, selected: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle().fill(fill)
                .frame(width: 40, height: 40)
                .padding(3)
                .overlay {
                    if selected {
                        Circle().strokeBorder(Color.primary, lineWidth: 2)
                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white).shadow(radius: 2)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
            Toggle("Liquid Glass", isOn: palette.$glass)
            if palette.glass {
                LabeledContent("Прозорість", value: "\(Int((1 - palette.opacity) * 100))%")
                Slider(value: Binding(get: { 1 - palette.opacity }, set: { palette.opacity = 1 - $0 }), in: 0.1...1)
                    .accessibilityLabel("Прозорість")
            }
            Toggle("Градієнт фону", isOn: palette.$gradient)
            Toggle(T("Фон з обкладинки"), isOn: palette.$ambient)
            Toggle(T("Компактний мініплеєр"), isOn: palette.$compact)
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
        palette.theme = 2
        palette.hue = 0.976
        palette.mono = false
        palette.dense = false
        palette.paper = 4
        palette.scale = 0
        palette.glass = true
        palette.ambient = true
        palette.compact = false
        palette.opacity = 0.34
        palette.intensity = 0.76
        palette.gradient = true
        palette.blur = 10
        palette.themeID = ""
        palette.accentID = ""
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
    @State private var hot = PhonePolicy.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduced
    @EnvironmentObject private var player: PlayerController

    private func update() {
        limited = PhonePolicy.energySaving
        hot = PhonePolicy.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        player.powerChanged()
    }

    /// Heat, battery, network and «Енергозбереження» never stop motion (F33): they only simplify the costly
    /// layers. «Зменшення руху» keeps every change animated, as a short fade-like ease without springs.
    static func adjust(_ transaction: inout Transaction, reduced: Bool) {
        if reduced, transaction.animation != nil { transaction.animation = .easeOut(duration: 0.2) }
    }

    func body(content: Content) -> some View {
        content.transaction { [reduced] t in Self.adjust(&t, reduced: reduced) }
        .environment(\.phoneLimited, limited || forced)
        .environment(\.phoneHot, hot)
        .onReceive(NotificationCenter.default.publisher(for: PhoneResources.changed)) { _ in update() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            CoverMemory.clear()
            player.clearPreloading()
        }
        // Decoded pictures are read again from disk; the app is smaller while it plays in the background.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in CoverMemory.clear() }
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
