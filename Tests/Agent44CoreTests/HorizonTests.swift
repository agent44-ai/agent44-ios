import XCTest
@testable import Agent44Core

final class HorizonTests: XCTestCase {
    func testPlanetMixesFromTheBrand() {
        let planet = HorizonPlanet(brand: RGBColor(hex: 0x2F6BFF))
        // The rim is lighter than the brand and the core is near the night colour.
        XCTAssertGreaterThan(planet.rim.red + planet.rim.green + planet.rim.blue, RGBColor(hex: 0x2F6BFF).red + RGBColor(hex: 0x2F6BFF).green + RGBColor(hex: 0x2F6BFF).blue)
        XCTAssertLessThan(planet.core.red + planet.core.green + planet.core.blue, 0.4)
        XCTAssertEqual(planet.stops.map(\.location), [0, 0.2, 0.42, 0.68, 1])
    }

    func testEyeProportionsMatchTheWeb() {
        let big = HorizonEyeLayout(size: 40)
        XCTAssertEqual(big.width, 4, accuracy: 1e-9)
        XCTAssertEqual(big.height / big.width, 1.85, accuracy: 1e-9)
        XCTAssertEqual(big.offset * 2 / big.width, 2.9, accuracy: 1e-9)
        XCTAssertEqual(big.centreY, 40 * 0.47, accuracy: 1e-9)
        let small = HorizonEyeLayout(size: 20)
        XCTAssertEqual(small.width, 2.4, accuracy: 1e-9)
        XCTAssertEqual(small.centreY, 10, accuracy: 1e-9)
    }
}
