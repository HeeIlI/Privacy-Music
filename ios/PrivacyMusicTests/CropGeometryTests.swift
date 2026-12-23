import UIKit
import XCTest
@testable import PrivacyMusic

final class CropGeometryTests: XCTestCase {
    func testPictureAlwaysCoversTheFrame() {
        let frame = CGSize(width: 390, height: 216)
        for image in [CGSize(width: 4000, height: 3000), CGSize(width: 600, height: 2400)] {
            for zoom in [CGFloat(1), 2.5, 4] {
                let placed = CropGeometry.rect(image: image, frame: frame, zoom: zoom,
                                               offset: CGSize(width: 5000, height: -5000))
                XCTAssertLessThanOrEqual(placed.minX, 0.01)
                XCTAssertLessThanOrEqual(placed.minY, 0.01)
                XCTAssertGreaterThanOrEqual(placed.maxX, frame.width - 0.01)
                XCTAssertGreaterThanOrEqual(placed.maxY, frame.height - 0.01)
            }
        }
    }

    func testSavedPictureHasTheFrameShape() {
        let source = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 800)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
        }
        let saved = CropGeometry.render(source, frame: CGSize(width: 390, height: 195), zoom: 1,
                                        offset: .zero, pixels: 1600)
        XCTAssertEqual(saved.size, CGSize(width: 1600, height: 800))
    }
}
