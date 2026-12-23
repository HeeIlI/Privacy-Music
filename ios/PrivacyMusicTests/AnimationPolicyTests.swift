import SwiftUI
import XCTest
@testable import PrivacyMusic

/// F33: a warm phone or energy saving must never switch animations off.
final class AnimationPolicyTests: XCTestCase {
    func testMotionIsLeftAloneWithoutReduceMotion() {
        var transaction = Transaction(animation: .spring())
        PhonePower.adjust(&transaction, reduced: false)
        XCTAssertNotNil(transaction.animation)
        XCTAssertFalse(transaction.disablesAnimations)
    }

    func testReduceMotionKeepsAShortEase() {
        var transaction = Transaction(animation: .spring())
        PhonePower.adjust(&transaction, reduced: true)
        XCTAssertEqual(transaction.animation, .easeOut(duration: 0.2))
        XCTAssertFalse(transaction.disablesAnimations)
    }
}
