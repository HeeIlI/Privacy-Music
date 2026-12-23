import SwiftUI
import XCTest
@testable import PrivacyMusic

@MainActor
final class TrackRowTests: XCTestCase {
    /// Short and long artist names, the download mark on some rows: every length ends on one edge.
    func testDurationColumnAligned() {
        for size in [DynamicTypeSize.large, .xLarge] {
            let names = ["AIR", "Adele", "Billie Eilish", "John Powell, Hans Zimmer",
                         "The London Symphony Orchestra and Chorus", "Дуже довге ім'я виконавця, яке не вміщується в жодний рядок"]
            var edges: [CGFloat] = []
            let rows = VStack(spacing: 8) {
                ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                    TrackColumns(title: "Song " + name, subtitle: name, duration: Double(59 + index * 137)) {
                        Color.gray.frame(width: 48, height: 48)
                    } marks: {
                        if index.isMultiple(of: 2) { Image(systemName: "arrow.down.circle.fill") }
                    }
                }
            }
            .frame(width: 350)
            .environment(\.dynamicTypeSize, size)
            .onPreferenceChange(DurationEdgeKey.self) { edges = $0 }

            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            window.rootViewController = UIHostingController(rootView: rows)
            window.isHidden = false
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            window.isHidden = true

            XCTAssertEqual(edges.count, names.count, "\(size)")
            guard let first = edges.first else { continue }
            for edge in edges { XCTAssertEqual(edge, first, accuracy: 0.5, "\(size)") }
        }
    }
}
