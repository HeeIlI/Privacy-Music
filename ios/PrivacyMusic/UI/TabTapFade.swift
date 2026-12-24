import UIKit

/// A tap on the bar turns the page in one frame. What was on screen stays over the new page for a moment and
/// fades away, slipping a little to the side it leaves by. Only a picture moves: the pages, their scroll
/// position and the swipe are not touched.
@MainActor enum TabTapFade {
    private static weak var shown: UIView?

    /// - Parameter dock: the height at the bottom that belongs to the mini player and the bar; they stay as they are.
    static func run(dock: CGFloat, forward: Bool, slide: Bool) {
        cancel()
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let picture = window.snapshotView(afterScreenUpdates: false) else { return }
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
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            picture.alpha = 0
            if slide { picture.transform = CGAffineTransform(translationX: forward ? -24 : 24, y: 0) }
        } completion: { _ in picture.removeFromSuperview() }
    }

    /// A finger took the pages, or another tap came.
    static func cancel() {
        shown?.layer.removeAllAnimations()
        shown?.removeFromSuperview()
        shown = nil
    }
}
