import XCTest
@testable import PrivacyMusic

/// The background rules in all 512 work states, against a literal copy of the formulas they replaced.
final class WorkPolicyGoldenTests: XCTestCase {
    private var states: [WorkState] {
        let thermals: [ProcessInfo.ThermalState] = [.nominal, .fair, .serious, .critical]
        return thermals.flatMap { thermal in
            (0..<128).map { bits in
                func on(_ i: Int) -> Bool { bits & (1 << i) != 0 }
                return WorkState(cellular: on(0), constrained: on(1), lowPower: on(2), thermal: thermal, background: on(3),
                                 eco: on(4), dataSaving: on(5), resolveOff: on(6))
            }
        }
    }

    private func hot(_ s: WorkState) -> Bool { s.thermal == .serious || s.thermal == .critical }
    private func oldEnergySaving(_ s: WorkState) -> Bool {
        (s.constrained || s.background) || (s.eco || s.lowPower || s.thermal != .nominal)
    }
    private func oldDeferExtras(_ s: WorkState) -> Bool { s.background || s.thermal == .serious || s.thermal == .critical }
    private func oldCanResolveAhead(_ s: WorkState) -> Bool { !s.resolveOff && !s.constrained }
    private func oldCanBufferAhead(_ s: WorkState) -> Bool {
        oldCanResolveAhead(s) && !s.dataSaving && !s.eco && !hot(s)
    }
    private func oldCanMix(_ s: WorkState) -> Bool { !s.eco && !hot(s) }
    private func oldCool(_ s: WorkState) -> Bool { s.thermal == .nominal && !s.lowPower }
    private func oldMayFetch(_ s: WorkState, mobile: Bool) -> Bool {
        !s.constrained && !s.lowPower && s.thermal == .nominal && (!s.cellular || mobile)
    }
    private func oldListening(_ s: WorkState) -> Bool { s.thermal == .nominal }

    func testEveryRuleAnswersAsBeforeInEveryState() {
        XCTAssertEqual(states.count, 512)
        for s in states {
            XCTAssertEqual(PhonePolicy.energySaving(s), oldEnergySaving(s), "\(s)")
            XCTAssertEqual(PhonePolicy.deferExtras(s), oldDeferExtras(s), "\(s)")
            XCTAssertEqual(PhonePolicy.canResolveAhead(s), oldCanResolveAhead(s), "\(s)")
            XCTAssertEqual(PhonePolicy.canBufferAhead(s), oldCanBufferAhead(s), "\(s)")
            XCTAssertEqual(PhonePolicy.canMix(s), oldCanMix(s), "\(s)")
            XCTAssertEqual(PhonePolicy.analysisAllowed(s), oldCool(s), "\(s)")
            XCTAssertEqual(PhonePolicy.voiceAllowed(s), oldListening(s), "\(s)")
            for mobile in [false, true] {
                XCTAssertEqual(PhonePolicy.mixFetchAllowed(s, mobile: mobile), oldMayFetch(s, mobile: mobile), "\(s)")
            }
        }
    }
}
