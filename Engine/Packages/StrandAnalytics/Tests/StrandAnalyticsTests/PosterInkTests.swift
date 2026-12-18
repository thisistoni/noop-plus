import XCTest
@testable import StrandAnalytics

/// A picture laid on someone's photo: which text colour, and how much veil.
final class PosterInkTests: XCTestCase {
    func testDarkPhotoGetsWhiteTextAndTheLeastVeil() {
        let l = (0..<200).map { 0.01 + Double($0 % 10) * 0.004 }
        XCTAssertTrue(PosterInk.light(l))
        XCTAssertEqual(PosterInk.veil(light: l), PosterInk.lightVeil.lowerBound)
    }

    func testBrightPhotoGetsDarkTextAndTheLeastVeil() {
        let l = (0..<200).map { 0.7 + Double($0 % 10) * 0.02 }
        XCTAssertFalse(PosterInk.light(l))
        XCTAssertEqual(PosterInk.veil(dark: l), PosterInk.darkVeil.lowerBound)
    }

    func testVeilGrowsWithTheBrightPartsButStopsAtItsBound() {
        let mid = Array(repeating: 0.25, count: 50), bright = Array(repeating: 0.9, count: 50)
        let v = PosterInk.veil(light: mid)
        XCTAssertEqual(v, 1 - PosterInk.dim / 0.25, accuracy: 1e-9)                 // the brightest tenth ends at `dim`
        XCTAssertGreaterThan(v, PosterInk.lightVeil.lowerBound)
        XCTAssertEqual(PosterInk.veil(light: bright), PosterInk.lightVeil.upperBound)  // never more than this
        XCTAssertEqual(PosterInk.veil(dark: Array(repeating: 0.0, count: 50)), PosterInk.lift, accuracy: 1e-9)
        XCTAssertEqual(PosterInk.veil(dark: Array(repeating: 0.2, count: 50)), (PosterInk.lift - 0.2) / 0.8, accuracy: 1e-9)
    }

    func testBusyPhotoGetsMoreVeil() {
        // A city at night, ten samples a row: nearly black with a light on every other sample. Dark enough for the least veil, but restless.
        let lights = (0..<200).map { $0 % 2 == 0 ? 0.02 : 0.12 }
        XCTAssertEqual(PosterInk.veil(light: lights), PosterInk.lightVeil.lowerBound)
        let b = PosterInk.busy(lights, across: 10)
        XCTAssertEqual(b, 1)
        XCTAssertEqual(PosterInk.veil(light: lights, busy: b), PosterInk.lightVeil.upperBound, accuracy: 1e-9)
        XCTAssertEqual(PosterInk.veil(dark: Array(repeating: 0.9, count: 200), busy: 1), PosterInk.darkVeil.upperBound, accuracy: 1e-9)
        // An even sky is calm, and so is one edge between sky and ground. Half busy gives half the way.
        XCTAssertEqual(PosterInk.busy(Array(repeating: 0.5, count: 200), across: 10), 0)
        XCTAssertEqual(PosterInk.busy((0..<2000).map { $0 % 100 < 50 ? 0.6 : 0.05 }, across: 100), 0)
        XCTAssertEqual(PosterInk.veil(light: lights, busy: 0.5), (PosterInk.lightVeil.lowerBound + PosterInk.lightVeil.upperBound) / 2, accuracy: 1e-9)
        XCTAssertEqual(PosterInk.busy([], across: 10), 0)
    }

    func testHalfBrightHalfDarkGoesByTheHarderPart() {
        // Mostly bright sky with a little dark ground: dark text; the other way round: white text.
        XCTAssertFalse(PosterInk.light(Array(repeating: 0.8, count: 80) + Array(repeating: 0.03, count: 20)))
        XCTAssertTrue(PosterInk.light(Array(repeating: 0.8, count: 20) + Array(repeating: 0.03, count: 80)))
    }

    func testContrastAndShares() {
        XCTAssertEqual(PosterInk.contrast(1, 0), 21, accuracy: 1e-9)
        XCTAssertEqual(PosterInk.contrast(0.2, 0.2), 1)
        XCTAssertEqual(PosterInk.at([5, 1, 3, 2, 4], 0.5), 3)
        XCTAssertEqual(PosterInk.at([], 0.5), 0)
        XCTAssertTrue(PosterInk.light([]))
    }
}
