import SwiftUI
import UIKit

/// «Класична навігація» keeps the system tabs, which do not turn by a swipe: a sideways swipe on a tab's first
/// screen goes to the neighbouring tab. Rows that scroll sideways keep their own swipe.
struct TabSwipe: UIViewControllerRepresentable {
    /// -1 to the tab on the left, 1 to the one on the right.
    let turn: (Int) -> Void

    final class Probe: UIViewController, UIGestureRecognizerDelegate {
        var turn: (Int) -> Void = { _ in }
        private weak var watched: UIView?
        private lazy var pan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            return pan
        }()

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let view = navigationController?.view, watched !== view else { return }
            watched?.removeGestureRecognizer(pan)
            view.addGestureRecognizer(pan)
            watched = view
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            guard pan.state == .ended, let view = pan.view else { return }
            let distance = pan.translation(in: view).x, speed = pan.velocity(in: view).x
            guard abs(distance) > 80 || (abs(distance) > 30 && abs(speed) > 500) else { return }
            turn(distance < 0 ? 1 : -1)
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            // Only the tab's first screen: deeper down a swipe belongs to «back».
            guard navigationController?.viewControllers.count == 1, presentedViewController == nil else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > 1.5 * abs(velocity.y)
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is UISlider { return false }
                if let scroll = current as? UIScrollView, scroll.contentSize.width > scroll.bounds.width + 1 {
                    return false
                }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView || other is UILongPressGestureRecognizer
        }

        /// A sideways swipe over a row or a button must not also tap it: taps wait until the swipe has failed.
        /// Scrolling and long-press menus do not wait.
        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            !(other.view is UIScrollView && other is UIPanGestureRecognizer) && !(other is UILongPressGestureRecognizer)
        }
    }

    func makeUIViewController(context: Context) -> Probe {
        let probe = Probe()
        probe.view.isUserInteractionEnabled = false
        probe.view.backgroundColor = .clear
        return probe
    }

    func updateUIViewController(_ controller: Probe, context: Context) { controller.turn = turn }
}
