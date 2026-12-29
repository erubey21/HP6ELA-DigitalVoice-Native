// SPDX-License-Identifier: GPL-3.0-or-later
// Opt-in runner (0.7.3): the complete C test suite (Scripts/test.sh, C_ONLY=1) with the Mac's own Apple Clang and
// AddressSanitizer/UBSan, started from Xcode on the M5. XCTest never compiles Tests/CTests by itself; this test only
// launches the same script the build campaign runs, so the C suite can be checked on the Mac without the campaign.
// Skipped unless the operator creates the flag file
//   ~/Downloads/HP6ELA – Development TEMP/pruebas-c-mac.habilitar
// The full output goes to pruebas-c-mac-<ISO>.txt in the same folder. No network, no credentials, no transmission.
import Foundation
import XCTest

final class MacCSuiteTests: XCTestCase {
    private var tempDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/HP6ELA – Development TEMP")
    }

    private func run(_ script: URL, root: URL, env extra: [String: String]) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path]
        p.currentDirectoryURL = root
        // A clean environment: Xcode's DYLD_* and build variables must not reach the sanitizer binaries.
        let inherited = ProcessInfo.processInfo.environment
        var env: [String: String] = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "es_ES.UTF-8", "CC": "/usr/bin/cc"]
        for k in ["HOME", "TMPDIR", "DEVELOPER_DIR", "USER"] { if let v = inherited[k] { env[k] = v } }
        for (k, v) in extra { env[k] = v }
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()     // drains while the script runs
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    func testCSuiteWithAppleClangAndSanitizers() throws {
        let flag = tempDir.appendingPathComponent("pruebas-c-mac.habilitar")
        guard FileManager.default.fileExists(atPath: flag.path) else {
            throw XCTSkip("pruebas C en el Mac desactivadas (sin \(flag.lastPathComponent))")
        }
        // …/Tests/DVNativeTests/MacCSuiteTests.swift → project root
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = root.appendingPathComponent("Scripts/test.sh")
        XCTAssertTrue(FileManager.default.fileExists(atPath: script.path), "Scripts/test.sh at \(root.path)")
        let started = Date()
        let (rc, text) = try run(script, root: root, env: ["C_ONLY": "1"])
        let (selfRC, selfText) = try run(script, root: root, env: ["C_SANITIZER_SELFTEST": "1"])
        let secs = String(format: "%.0f s", Date().timeIntervalSince(started))
        let version = Process.compilerVersion()
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let report = """
        Pruebas C completas en el Mac (C_ONLY=1 Scripts/test.sh, ASan + UBSan)
        Compilador: \(version)
        Código de salida: \(rc) · duración total \(secs)
        Autodiagnóstico del informe de sanitizers (debe fallar con «FALLO SANITIZER»): código \(selfRC), \
        \(selfText.contains("FALLO SANITIZER en san_selftest") ? "detectado" : "NO detectado")

        \(text)
        """
        try report.write(to: tempDir.appendingPathComponent("pruebas-c-mac-\(stamp).txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(rc, 0, "C suite failed on the Mac; see pruebas-c-mac-\(stamp).txt")
        XCTAssertTrue(text.contains("test_iax2: 273 comprobaciones, 0 fallos"), "IAX2 C checks")
        XCTAssertFalse(text.contains("AddressSanitizer"), "no sanitizer report")
        XCTAssertNotEqual(selfRC, 0); XCTAssertTrue(selfText.contains("FALLO SANITIZER en san_selftest"), "sanitizer failures are named")
    }
}

private extension Process {
    /// First line of `cc --version` (Apple Clang on the Mac).
    static func compilerVersion() -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/cc")
        p.arguments = ["--version"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "desconocido" }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: d, as: UTF8.self).split(separator: "\n").first.map(String.init) ?? "desconocido"
    }
}
