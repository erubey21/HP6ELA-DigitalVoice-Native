// swift-tools-version: 5.10
// HP6ELA Digital Voice Native (línea 2.x, en desarrollo; versión en el archivo VERSION). No sustituye ni modifica la 0.4.0 estable.
// Las bibliotecas C de terceros (Codec 2; mbelib-neo en la fase C) se compilan desde fuente fijada con
// Scripts/prepare-deps.sh en Vendor/build/<arquitectura> y se enlazan estáticamente.
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let vendor = "\(root)/Vendor/build/arm64"
// Línea estable 0.4.0 como dependencia de solo lectura (su DVCore ya es un producto de biblioteca).
let stablePath = "\(root)/../HP6ELA-DigitalVoice"
let hasStable = FileManager.default.fileExists(atPath: "\(stablePath)/Package.swift")

var targets: [Target] = [
    // Cabeceras públicas: Sources/<target>/include con module.modulemap explícito.
    .target(name: "CDVProto", path: "Sources/CDVProto", publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-Wall", "-Wextra"])]),
    // Codec 2 (M17) y mbelib-neo (AMBE 2400, AMBE+2 2450, IMBE 4400) ya compilados (estáticos, arm64) en
    // Vendor/build/arm64 por Scripts/prepare-deps.sh --with-mbelib. Swift solo ve los envoltorios m17v_* y dvv_*.
    .target(name: "CDVCodec", path: "Sources/CDVCodec", publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-Wall", "-Wextra", "-I\(vendor)/include"])],
            linkerSettings: [.unsafeFlags(["-L\(vendor)/lib"]), .linkedLibrary("codec2"), .linkedLibrary("mbe-neo")]),
    // Capa DMR (fase D): ráfagas, LC, EMB, DMRD, sesión Homebrew y puente de voz sobre dv_vocoder. Portable (macOS/iOS).
    .target(name: "CDVDMR", dependencies: ["CDVCodec"], path: "Sources/CDVDMR", publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-Wall", "-Wextra"])]),
    // Fase E: YSF DN y NXDN (tramas, red del reflector, voz y enlace) sobre el mismo motor dv_vocoder. Portables (macOS/iOS).
    .target(name: "CDVYSF", dependencies: ["CDVCodec"], path: "Sources/CDVYSF", publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-Wall", "-Wextra"])]),
    .target(name: "CDVNXDN", dependencies: ["CDVCodec"], path: "Sources/CDVNXDN", publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-Wall", "-Wextra"])]),
    // Phase F: P25 (P25Gateway/P25Reflector network records, IMBE voice, link). Portable (macOS/iOS).
    .target(name: "CDVP25", dependencies: ["CDVCodec"], path: "Sources/CDVP25", publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-Wall", "-Wextra"])]),
    // Phase I: D-STAR (header/CRC, slow data, DExtra/DPlus/DCS packets, voice streams, reflector link). Portable.
    .target(name: "CDVDSTAR", dependencies: ["CDVCodec"], path: "Sources/CDVDSTAR", publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-Wall", "-Wextra"])]),
    // Phase G: IAX2 client core for AllStarLink (RFC 5456, G.711 µ-law, RADIO_KEY/UNKEY). No vocoder. Portable (macOS/iOS).
    .target(name: "CDVIAX", path: "Sources/CDVIAX", publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-Wall", "-Wextra"])]),
    .target(name: "DVBackend", path: "Sources/DVBackend"),
    // Sesiones YSF y NXDN en Swift. Sin AppKit: reutilizables en iOS.
    .target(name: "DVYSF", dependencies: ["CDVYSF", "DVBackend", "DVLocalBackend"], path: "Sources/DVYSF"),
    .target(name: "DVNXDN", dependencies: ["CDVNXDN", "DVBackend", "DVLocalBackend"], path: "Sources/DVNXDN"),
    .target(name: "DVP25", dependencies: ["CDVP25", "DVBackend", "DVLocalBackend"], path: "Sources/DVP25"),
    .target(name: "DVDSTAR", dependencies: ["CDVDSTAR", "DVBackend", "DVLocalBackend"], path: "Sources/DVDSTAR"),
    // Phase G: AllStarLink (IAX2 session, ASL002 App Authentication, DNS SRV node lookup). No AppKit (reusable on iOS).
    .target(name: "DVAllStar", dependencies: ["CDVIAX", "DVBackend", "DVLocalBackend"], path: "Sources/DVAllStar"),
    // Credenciales en el llavero (Security.framework). Sin AppKit.
    .target(name: "DVCredentials", path: "Sources/DVCredentials", linkerSettings: [.linkedFramework("Security")]),
    // Modelo y motor DMR en Swift (perfiles, opciones, sesión). Sin AppKit: reutilizable en iOS.
    .target(name: "DVDMR", dependencies: ["CDVDMR", "DVBackend", "DVLocalBackend"], path: "Sources/DVDMR"),
    .target(name: "DVAudioEngine", path: "Sources/DVAudioEngine"),
    // Estado de la app sin interfaz (0.4.2): p. ej. el icono de la barra de menús, protegido contra ecos de AppKit
    // que provocaban un bucle de actualización de SwiftUI. Solo Observation: probable con XCTest y portable a iOS.
    .target(name: "DVAppState", path: "Sources/DVAppState"),
    .target(name: "DVDirectory", path: "Sources/DVDirectory"),
    .target(name: "DVActivity", dependencies: ["DVBackend"], path: "Sources/DVActivity", linkerSettings: [.linkedLibrary("sqlite3")]),
    // Aplicación gráfica (fase B). Scripts/build_app.sh la empaqueta como «HP6ELA Digital Voice Native.app».
    .executableTarget(name: "HP6ELADigitalVoiceNative",
                      dependencies: ["DVBackend", "DVLocalBackend", "DVAudioEngine", "DVDirectory", "DVActivity", "DVVocoder",
                                     "DVDMR", "DVCredentials", "DVAppState", "DVYSF", "DVNXDN", "DVP25", "DVDSTAR", "DVAllStar"],
                      path: "Sources/HP6ELADigitalVoiceNative"),
    .target(name: "DVLocalBackend", dependencies: ["DVBackend", "CDVProto", "CDVCodec"], path: "Sources/DVLocalBackend"),
    // Motor común de vocoders MBE para Swift (fase C): contextos por flujo, estadística y banco de rendimiento.
    .target(name: "DVVocoder", dependencies: ["CDVCodec"], path: "Sources/DVVocoder"),
    .executableTarget(name: "dvnative-m17", dependencies: ["DVLocalBackend", "DVBackend"], path: "Sources/dvnative-m17"),
    .testTarget(name: "DVNativeTests",
                dependencies: ["DVBackend", "DVLocalBackend", "CDVProto", "CDVCodec", "DVAudioEngine", "DVDirectory", "DVActivity", "DVVocoder",
                               "CDVDMR", "DVDMR", "DVCredentials", "DVAppState",
                               "CDVYSF", "CDVNXDN", "DVYSF", "DVNXDN", "CDVP25", "DVP25", "CDVDSTAR", "DVDSTAR", "CDVIAX", "DVAllStar"],
                path: "Tests/DVNativeTests"),
]
var dependencies: [Package.Dependency] = []
if hasStable {
    dependencies.append(.package(path: stablePath))
    targets.append(.target(name: "DVRemoteBackend",
                           dependencies: ["DVBackend", .product(name: "DVCore", package: "HP6ELA-DigitalVoice")],
                           path: "Sources/DVRemoteBackend"))
}

let package = Package(
    name: "HP6ELADigitalVoiceNative",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DVBackend", targets: ["DVBackend"]),
        .library(name: "DVLocalBackend", targets: ["DVLocalBackend"]),
        .library(name: "DVVocoder", targets: ["DVVocoder"]),
        .library(name: "DVDMR", targets: ["DVDMR"]),
        .library(name: "DVCredentials", targets: ["DVCredentials"]),
        .library(name: "DVAppState", targets: ["DVAppState"]),
        .library(name: "DVYSF", targets: ["DVYSF"]),
        .library(name: "DVNXDN", targets: ["DVNXDN"]),
        .library(name: "DVP25", targets: ["DVP25"]),
        .library(name: "DVDSTAR", targets: ["DVDSTAR"]),
        .library(name: "DVAllStar", targets: ["DVAllStar"]),
        .executable(name: "dvnative-m17", targets: ["dvnative-m17"]),
        .executable(name: "HP6ELADigitalVoiceNative", targets: ["HP6ELADigitalVoiceNative"]),
    ],
    dependencies: dependencies,
    targets: targets,
    cLanguageStandard: .c11
)
