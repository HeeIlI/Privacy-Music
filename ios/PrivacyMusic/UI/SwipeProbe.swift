import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Probe branch only (never merged): what happens to a swipe over the pager.
final class SwipeLog: ObservableObject {
    static let shared = SwipeLog()
    static let on = ProcessInfo.processInfo.arguments.contains("-probe.swipe")
    @Published var text = ""
    private var lines: [String] = []
    private let start = Date()

    func add(_ line: String) {
        guard Self.on else { return }
        lines.append(String(format: "%.2f ", Date().timeIntervalSince(start)) + line)
        if lines.count > 40 { lines.removeFirst(lines.count - 40) }
        DispatchQueue.main.async { self.text = self.lines.joined(separator: " | ") }
    }
}

/// Watches every touch of the window and says which view took it and what the pan recognizers above it did.
final class ProbeRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private var watched: [UIGestureRecognizer] = []
    private var from = CGPoint.zero
    private var moves = 0

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = touches.first else { return }
        from = touch.location(in: view)
        moves = 0
        watched = []
        var chain: [String] = []
        var scrolls: [String] = []
        var current = touch.view
        while let node = current {
            chain.append(String(describing: type(of: node)).prefix(28).description)
            for recognizer in node.gestureRecognizers ?? [] where recognizer is UIPanGestureRecognizer {
                watched.append(recognizer)
            }
            if let scroll = node as? UIScrollView {
                scrolls.append("x=\(Int(scroll.contentOffset.x))/\(Int(scroll.contentSize.width)) on=\(scroll.isScrollEnabled) drag=\(scroll.isDragging) dec=\(scroll.isDecelerating) anim=\(scroll.layer.animationKeys()?.count ?? 0)")
            }
            current = node.superview
        }
        SwipeLog.shared.add("touch \(Int(from.x)),\(Int(from.y)) hit=\(chain.prefix(3).joined(separator: "<")) scrolls[\(scrolls.joined(separator: "; "))] pans=\(watched.map { "\($0.state.rawValue)" }.joined())")
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        moves += 1
        if moves == 3 || moves == 12 { report("move\(moves)") }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let to = touches.first?.location(in: view) ?? .zero
        report("end dx=\(Int(to.x - from.x)) moves=\(moves)")
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        report("cancelled moves=\(moves)")
        state = .failed
    }

    private func report(_ label: String) {
        let states = watched.map { "\(String(describing: type(of: $0)).prefix(24))@\(String(describing: type(of: $0.view ?? UIView())).prefix(20)):\($0.state.rawValue)" }
        SwipeLog.shared.add("\(label) \(states.joined(separator: ","))")
    }
}

struct SwipeProbe: View {
    @ObservedObject private var log = SwipeLog.shared

    var body: some View {
        Text(log.text)
            .font(.system(size: 1))
            .lineLimit(1)
            .frame(width: 4, height: 4)
            .opacity(0.02)
            .accessibilityIdentifier("probe.log")
            .allowsHitTesting(false)
            .background(Installer().frame(width: 0, height: 0))
    }

    private struct Installer: UIViewRepresentable {
        final class Anchor: UIView {
            override func didMoveToWindow() {
                super.didMoveToWindow()
                guard let window, !(window.gestureRecognizers ?? []).contains(where: { $0 is ProbeRecognizer }) else { return }
                window.addGestureRecognizer(ProbeRecognizer())
            }
        }
        func makeUIView(context: Context) -> Anchor { Anchor() }
        func updateUIView(_ view: Anchor, context: Context) {}
    }
}
