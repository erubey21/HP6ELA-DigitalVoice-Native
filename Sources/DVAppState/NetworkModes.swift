// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The network modes the user can select, in mode-strip order. One list for the selector (AppModel.setMode), the restore
/// of the saved mode (AppSettings) and the Last Heard protocol filter, so a mode enabled in the strip cannot be refused
/// silently by a stale copy of the list (0.9.0-rc2: D-STAR was enabled in the strip but missing from AppSettings.modes,
/// so setMode ignored the click).
public enum NetworkModes {
    public static let all = ["M17", "DMR", "YSF", "FCS", "D-STAR", "NXDN", "P25", "ASL"]

    public static func isSelectable(_ mode: String) -> Bool { all.contains(mode) }

    /// Whether a click on `mode` changes the active mode (same rule as AppModel.setMode).
    public static func shouldSwitch(from current: String, to mode: String) -> Bool { mode != current && isSelectable(mode) }

    /// Mode to restore from saved settings: an unknown value falls back to M17.
    public static func restored(_ saved: String) -> String { isSelectable(saved) ? saved : "M17" }
}
