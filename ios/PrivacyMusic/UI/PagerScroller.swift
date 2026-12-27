import SwiftUI
import UIKit

/// The pager's own UIScrollView, so that a tap turns the pages with the same glide as a finger: the pages
/// themselves move, with no picture of the screen over them.
@MainActor final class PagerScroller {
    /// A view inside the pages' content, or the scroll view itself.
    weak var probe: UIView?

    var view: UIScrollView? {
        var found = probe
        while let current = found, !(current is UIScrollView) { found = current.superview }
        return found as? UIScrollView
    }

    static func offset(index: Int, width: CGFloat) -> CGPoint { CGPoint(x: CGFloat(index) * width, y: 0) }

    func at(_ index: Int) -> Bool {
        guard let view, view.bounds.width > 0 else { return false }
        return abs(view.contentOffset.x - CGFloat(index) * view.bounds.width) <= 0.5
    }

    /// False: there is no scroll view yet, and the caller turns the page its own way.
    @discardableResult func turn(to index: Int, animated: Bool) -> Bool {
        guard let view, view.bounds.width > 0 else { return false }
        let target = CGPoint(x: Self.offset(index: index, width: view.bounds.width).x, y: view.contentOffset.y)
        view.setContentOffset(target, animated: animated && !at(index))
        return true
    }
}

/// Stands behind the pages and lets `PagerScroller` find the scroll view that holds them.
struct PagerScrollerProbe: UIViewRepresentable {
    let scroller: PagerScroller

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        scroller.probe = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { scroller.probe = view }
}
