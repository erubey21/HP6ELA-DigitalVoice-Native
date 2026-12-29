// SPDX-License-Identifier: GPL-3.0-or-later
import DVDirectory
import SwiftUI

/// Directorio M17: búsqueda, favoritos, recientes, entradas manuales y actualización segura.
struct DirectoryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var onlyFavorites = false
    @State private var selection: M17Reflector.ID?
    @State private var newName = "M17-"
    @State private var newHost = ""
    @State private var newPort = "17000"
    @State private var addError: String?

    private var rows: [M17Reflector] {
        let t = query.trimmingCharacters(in: .whitespaces)
        let found = t.isEmpty ? model.reflectors : model.reflectors.filter {
            $0.name.localizedCaseInsensitiveContains(t) || $0.host.localizedCaseInsensitiveContains(t) || $0.info.localizedCaseInsensitiveContains(t)
        }
        return onlyFavorites ? found.filter { model.settings.favorites.contains($0.name) } : found
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Directorio de reflectores M17").font(.title3.weight(.semibold))
                Spacer()
                Button(model.directoryBusy ? "Actualizando…" : "Actualizar ahora") { model.updateDirectory() }
                    .disabled(model.directoryBusy)
            }
            statusLine
            HStack {
                TextField("Buscar por nombre, dirección o descripción", text: $query).textFieldStyle(.roundedBorder)
                Toggle("Solo favoritos", isOn: $onlyFavorites)
            }
            if !model.settings.recent.isEmpty {
                Text("Recientes: " + model.settings.recent.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
            Table(rows, selection: $selection) {
                TableColumn("★") { r in
                    Button { model.toggleFavorite(r.name) } label: {
                        Image(systemName: model.settings.favorites.contains(r.name) ? "star.fill" : "star")
                    }.buttonStyle(.borderless)
                }.width(28)
                TableColumn("Nombre") { r in Text(r.name).monospaced() }.width(min: 80, ideal: 90)
                TableColumn("Dirección") { r in Text(r.host).textSelection(.enabled) }.width(min: 120, ideal: 200)
                TableColumn("Puerto") { r in Text(String(r.port)).monospacedDigit() }.width(min: 50, ideal: 60)
                TableColumn("Descripción") { r in Text(r.info) }.width(min: 80, ideal: 160)
                TableColumn("Fuente") { r in
                    HStack(spacing: 4) {
                        if r.conflict != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                        if r.insecureOnly == true { Image(systemName: "lock.open").foregroundStyle(.secondary) }
                        if r.staleOnly == true { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(.secondary) }
                        Text(r.source ?? r.origin.rawValue)
                    }
                    .help(Self.sourceHelp(r))
                }.width(min: 80, ideal: 140)
            }
            .frame(minHeight: 280)
            GroupBox("Añadir reflector manual (p. ej. un mrefd de laboratorio)") {
                HStack {
                    TextField("M17-XXX / URFxxx / VEXxxx", text: $newName).frame(width: 150)
                    TextField("IPv4, IPv6 o nombre DNS", text: $newHost)
                    TextField("puerto", text: $newPort).frame(width: 70)
                    Button("Añadir") { addError = model.addCustomReflector(name: newName, host: newHost, port: newPort) }
                    if let sel = selection, model.reflectors.first(where: { $0.name == sel })?.origin == .user {
                        Button("Quitar \(sel)") { model.removeCustomReflector(sel); selection = nil }
                    }
                    if let sel = selection, model.reflectors.first(where: { $0.name == sel })?.conflict?.contains("destino verificado") == true {
                        Button("Aceptar la dirección publicada para \(sel)") { model.forgetVerified(sel) }
                            .help("Olvida el destino verificado de \(sel) y usa el que publican las listas.")
                    }
                }
                if let e = addError { Text(e).font(.caption).foregroundStyle(.red) }
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Usar seleccionado") {
                    if let s = selection { model.settings.reflector = s }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil || model.link != .idle)
            }
            if model.link != .idle {
                Text("Desconecte antes de cambiar de reflector: el destino no cambia durante un enlace.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(minWidth: 720, minHeight: 560)
    }

    static func sourceHelp(_ r: M17Reflector) -> String {
        var t: [String] = [r.origin == .user ? "Entrada manual" : "Fuente: \(r.source ?? r.origin.rawValue)"]
        if let f = r.family { t.append("Tipo: \(f.title)") }
        if let c = r.conflict { t.append("Otra fuente publica \(c)") }
        if r.insecureOnly == true { t.append("Solo lo publica un espejo HTTP sin cifrar") }
        if r.staleOnly == true { t.append("Solo aparece en una lista desactualizada") }
        if r.assumedPort == true { t.append("Puerto 17000 supuesto: DVRef no publica el puerto M17 de los URFD") }
        if let a = r.addresses, !a.isEmpty { t.append("También: " + a.joined(separator: ", ")) }
        return t.joined(separator: "\n")
    }

    private var statusLine: some View {
        let s = model.directoryStatus
        var parts = ["\(s.entries) reflectores"]
        if let f = s.loadedFrom { parts.append("fuente: \(f.rawValue)") }
        if let d = s.lastUpdate { parts.append("actualizado \(d.formatted(date: .abbreviated, time: .shortened))") }
        if let src = s.lastSource { parts.append(src) }
        return VStack(alignment: .leading, spacing: 2) {
            Text(parts.joined(separator: " · ")).font(.caption)
            if let e = s.lastError { Text("Última actualización rechazada o fallida: \(e). Se conserva la copia válida.").font(.caption).foregroundStyle(.orange) }
        }
    }
}
