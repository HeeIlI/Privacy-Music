import UIKit

/// A tap on the bar turns the page in one frame. What was on screen stays over the new page and slides off it,
/// to the left for a tab further right and the other way round, like a page being turned. With Reduce Motion it
/// fades instead. Only a picture moves: the pages, their scroll position and the swipe are not touched.
@MainActor enum TabTapFade {
    private static weak var shown: UIView?

    /// - Parameter dock: the height at the bottom that belongs to the mini player and the bar; they stay as they are.
    static func run(dock: CGFloat, forward: Bool, slide: Bool) {
        cancel()
        guard let window = keyWindow, let picture = window.snapshotView(afterScreenUpdates: false) else { return }
        let top = window.safeAreaInsets.top
        let mask = CALayer()
        mask.backgroundColor = UIColor.black.cgColor
        mask.frame = CGRect(x: 0, y: top, width: window.bounds.width, height: max(0, window.bounds.height - top - dock))
        picture.layer.mask = mask
        picture.isUserInteractionEnabled = false
        picture.accessibilityElementsHidden = true
        picture.accessibilityIdentifier = "pager.tapFade"
        window.addSubview(picture)
        shown = picture
        // The edge that leaves casts a little shade, so that two dark pages do not run into each other.
        let width = window.bounds.width
        let shade = CAGradientLayer()
        shade.colors = [UIColor.black.withAlphaComponent(0.25).cgColor, UIColor.clear.cgColor]
        shade.startPoint = CGPoint(x: forward ? 0 : 1, y: 0.5)
        shade.endPoint = CGPoint(x: forward ? 1 : 0, y: 0.5)
        shade.frame = CGRect(x: forward ? width : -16, y: top, width: 16, height: mask.frame.height)
        if slide {
            picture.layer.addSublayer(shade)
            // The mask takes the shade in too.
            mask.frame = mask.frame.insetBy(dx: -16, dy: 0)
        }
        UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            if slide {
                picture.transform = CGAffineTransform(translationX: forward ? -width : width, y: 0)
            } else {
                picture.alpha = 0
            }
        } completion: { _ in picture.removeFromSuperview() }
    }

    /// The bottom that belongs to the system bar and its accessory in Classic navigation.
    static func classicDock(window: UIWindow, miniTop: CGFloat?) -> CGFloat {
        func bar(_ controller: UIViewController?) -> UITabBar? {
            guard let controller else { return nil }
            if let tabs = controller as? UITabBarController { return tabs.tabBar }
            for child in controller.children { if let found = bar(child) { return found } }
            return nil
        }
        guard let tab = bar(window.rootViewController), !tab.isHidden else { return 0 }
        let top = min(tab.convert(tab.bounds, to: window).minY, miniTop ?? .infinity)
        return max(0, window.bounds.height - top)
    }

    /// The same fade over the system tabs, which turn a page in one frame by a tap and by a swipe alike.
    static func run(classicMiniTop: CGFloat?, forward: Bool, slide: Bool) {
        guard let window = keyWindow else { return }
        run(dock: classicDock(window: window, miniTop: classicMiniTop), forward: forward, slide: slide)
    }

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first
    }

    /// A finger took the pages, or another tap came.
    static func cancel() {
        shown?.layer.removeAllAnimations()
        shown?.removeFromSuperview()
        shown = nil
    }
}
