// SPDX-License-Identifier: GPL-3.0-or-later
// Herramienta de laboratorio del backend M17 autónomo (sin interfaz). Ejemplos:
//   dvnative-m17 --host 127.0.0.1 --port 17000 --reflector M17-HPL --module C --callsign HP6ELA --listen --seconds 30
//   dvnative-m17 --host 127.0.0.1 --port 17000 --reflector M17-HPL --module C --callsign HP6ELA --tx-file voz.s16 --lab --dst-parrot
// La TX solo se permite con --lab y hacia direcciones locales o privadas; nunca hacia reflectores públicos.
import Foundation
import DVBackend
import DVLocalBackend

func arg(_ name: String) -> String? {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
    return a[i + 1]
}
func flag(_ name: String) -> Bool { CommandLine.arguments.contains(name) }

guard let host = arg("--host"), let portS = arg("--port"), let port = UInt16(portS), let refl = arg("--reflector"),
      let modS = arg("--module"), let mod = modS.uppercased().first, let cs = arg("--callsign") else {
    FileHandle.standardError.write("uso: dvnative-m17 --host H --port P --reflector M17-XXX --module C --callsign INDICATIVO [--listen] [--seconds N] [--tx-file f.s16 --lab [--dst-parrot]]\n".data(using: .utf8)!)
    exit(2)
}
let seconds = Double(arg("--seconds") ?? "20") ?? 20
let txFile = arg("--tx-file")
if txFile != nil && !(flag("--lab") && M17TXPolicy.isLabHost(host)) {
    FileHandle.standardError.write("TX rechazada: solo se permite con --lab hacia direcciones locales o privadas.\n".data(using: .utf8)!)
    exit(3)
}
let target = DVTarget(host: host, port: port, reflector: refl, module: mod, listenOnly: flag("--listen"),
                      destinationOverride: flag("--dst-parrot") ? "#PARROT" : nil)
let backend = M17LocalBackend(txPolicy: M17TXPolicy(allowLabHosts: flag("--lab"), authorizedPublicTX: false))

let printer = Task {
    for await ev in backend.events { print(Date().formatted(date: .omitted, time: .standard), ev) }
}
do {
    try await backend.connect(target, callsign: cs)
} catch { print("error de conexión:", error.localizedDescription); exit(4) }

if let f = txFile {
    try? await Task.sleep(nanoseconds: 2_000_000_000)
    guard let data = FileManager.default.contents(atPath: f) else { print("no se puede leer \(f)"); exit(5) }
    let pcm = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }.map { Int16(littleEndian: $0) }
    do { try await backend.beginTX() } catch { print("TX denegada:", error.localizedDescription); exit(6) }
    var i = 0
    while i < pcm.count {                       // entrega a ritmo real, como lo haría el micrófono
        let n = min(320, pcm.count - i)
        await backend.sendPCM(Array(pcm[i..<i + n])); i += n
        try? await Task.sleep(nanoseconds: 40_000_000)
    }
    await backend.endTX()
}
try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
await backend.disconnect()
try? await Task.sleep(nanoseconds: 2_500_000_000)
printer.cancel()
