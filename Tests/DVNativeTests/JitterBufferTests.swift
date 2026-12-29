// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import DVLocalBackend

final class JitterBufferTests: XCTestCase {
    func testReorderAndGap() {
        var j = JitterBuffer<Int>(targetDepth: 3, maxDepth: 25)
        j.push(seq: 10, 10); j.push(seq: 12, 12)
        XCTAssertNil(j.pop())                       // aún llenando
        j.push(seq: 11, 11)
        var out: [Int?] = []
        j.push(seq: 14, 14)
        for _ in 0..<5 { if let o = j.pop() { if case .frame(let v) = o { out.append(v) } else { out.append(nil) } } }
        XCTAssertEqual(out, [10, 11, 12, nil, 14])
    }
    func testDuplicatesAndLate() {
        var j = JitterBuffer<Int>(targetDepth: 1, maxDepth: 25)
        j.push(seq: 5, 5); j.push(seq: 5, 5)
        XCTAssertEqual(j.duplicates, 1)
        _ = j.pop(); j.push(seq: 5, 5)
        XCTAssertEqual(j.late, 1)
    }
    func testWrapAround() {
        var j = JitterBuffer<Int>(targetDepth: 2, maxDepth: 25)
        j.push(seq: 0x7FFF, 1); j.push(seq: 0, 2)
        guard case .frame(let a)? = j.pop(), case .frame(let b)? = j.pop() else { return XCTFail() }
        XCTAssertEqual([a, b], [1, 2])
    }
    func testFlushReturnsInOrder() {
        var j = JitterBuffer<Int>(targetDepth: 5, maxDepth: 25)
        j.push(seq: 1, 1); j.push(seq: 3, 3); j.push(seq: 2, 2)
        XCTAssertEqual(j.flush(), [1, 2, 3])
        XCTAssertEqual(j.count, 0)
    }
}
