import SwiftUI

/// The picture's place inside the frame that is cut out (F8.1): it always covers the frame.
enum CropGeometry {
    /// Where the picture is drawn, in the frame's coordinates.
    static func rect(image: CGSize, frame: CGSize, zoom: CGFloat, offset: CGSize) -> CGRect {
        let fill = max(frame.width / image.width, frame.height / image.height) * zoom
        let size = CGSize(width: image.width * fill, height: image.height * fill)
        let allowed = CGSize(width: (size.width - frame.width) / 2, height: (size.height - frame.height) / 2)
        let x = min(allowed.width, max(-allowed.width, offset.width))
        let y = min(allowed.height, max(-allowed.height, offset.height))
        return CGRect(x: (frame.width - size.width) / 2 + x, y: (frame.height - size.height) / 2 + y,
                      width: size.width, height: size.height)
    }

    /// The offset after clamping, so a gesture does not run away past the edge.
    static func clamped(image: CGSize, frame: CGSize, zoom: CGFloat, offset: CGSize) -> CGSize {
        let placed = rect(image: image, frame: frame, zoom: zoom, offset: offset)
        return CGSize(width: placed.midX - frame.width / 2, height: placed.midY - frame.height / 2)
    }

    /// The framed part, `pixels` wide.
    static func render(_ image: UIImage, frame: CGSize, zoom: CGFloat, offset: CGSize, pixels: CGFloat) -> UIImage {
        let k = pixels / frame.width
        let placed = rect(image: image.size, frame: frame, zoom: zoom, offset: offset)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let output = CGSize(width: pixels, height: (frame.height * k).rounded())
        return UIGraphicsImageRenderer(size: output, format: format).image { _ in
            image.draw(in: CGRect(x: placed.minX * k, y: placed.minY * k,
                                  width: placed.width * k, height: placed.height * k))
        }
    }
}

struct ImageCropSheet<Overlay: View>: View {
    let image: UIImage
    /// Width to height of the frame.
    let aspect: CGFloat
    var circle = false
    /// Width of the saved picture.
    let pixels: CGFloat
    let done: (UIImage) -> Void
    /// What lies over the picture on the profile, so the person sees what it will hide.
    @ViewBuilder let overlay: () -> Overlay
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { geometry in
            let width = circle ? geometry.size.width - PD.margin * 2 : geometry.size.width
            let frame = CGSize(width: width, height: width / aspect)
            let liveZoom = min(4, max(1, zoom * pinch))
            let live = CGSize(width: offset.width + drag.width, height: offset.height + drag.height)
            let placed = CropGeometry.rect(image: image.size, frame: frame, zoom: liveZoom, offset: live)
            ZStack {
                // The whole picture, dimmed outside the frame.
                picture(placed, in: frame)
                Color.black.opacity(0.55)
                    .reverseMask { shape.frame(width: frame.width, height: frame.height) }
                    .allowsHitTesting(false)
                shape.stroke(Color.white.opacity(0.8), lineWidth: 1)
                    .frame(width: frame.width, height: frame.height)
                    .allowsHitTesting(false)
                overlay().frame(width: frame.width, height: frame.height).allowsHitTesting(false)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture()
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        offset = CropGeometry.clamped(image: image.size, frame: frame, zoom: zoom, offset: CGSize(
                            width: offset.width + value.translation.width, height: offset.height + value.translation.height))
                    }
                    .simultaneously(with: MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in
                            zoom = min(4, max(1, zoom * value.magnification))
                            offset = CropGeometry.clamped(image: image.size, frame: frame, zoom: zoom, offset: offset)
                        }))
            .accessibilityAction(named: Text(T("Збільшити"))) { zoom = min(4, zoom + 0.5) }
            .accessibilityAction(named: Text(T("Зменшити"))) { zoom = max(1, zoom - 0.5) }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Button(T("Скасувати")) { dismiss() }.buttonStyle(.pmText)
                    Spacer()
                    Button(T("Готово")) {
                        done(CropGeometry.render(image, frame: frame, zoom: zoom, offset: offset, pixels: pixels))
                        dismiss()
                    }.buttonStyle(.pmPrimary)
                }
                .padding(PD.margin)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private var shape: AnyShape {
        circle ? AnyShape(Circle()) : AnyShape(Rectangle())
    }

    private func picture(_ placed: CGRect, in frame: CGSize) -> some View {
        Image(uiImage: image).resizable()
            .frame(width: placed.width, height: placed.height)
            .offset(x: placed.midX - frame.width / 2, y: placed.midY - frame.height / 2)
    }
}

private extension View {
    func reverseMask<Mask: View>(@ViewBuilder _ mask: () -> Mask) -> some View {
        self.mask {
            Rectangle().overlay { mask().blendMode(.destinationOut) }.compositingGroup()
        }
    }
}
