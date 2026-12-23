import AppKit
import ClipCore

/// Opens the picker when one modifier key (⌘, ⌥, ⌃ or ⇧) is tapped twice quickly on its own. Seeing keys in
/// other apps needs Accessibility; without it, double-tapping works only while our own windows are in front.
final class DoubleTap {
    static let shared = DoubleTap()
    var onDoubleTap: () -> Void = {}
    var modifier = "" { didSet { if modifier != oldValue { install() } } }
    private var monitors: [Any] = []
    private var detector = DoubleTapDetector()

    static let flags: [String: UInt] = ["command": Shortcut.command, "option": Shortcut.option, "control": Shortcut.control, "shift": Shortcut.shift]

    private func install() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard let flag = Self.flags[modifier], !System.selfTest else { return }
        detector = DoubleTapDetector(flag: flag)
        let handle: (NSEvent) -> Void = { [weak self] e in
            guard let self else { return }
            if e.type == .keyDown { self.detector.otherKey(); return }
            if self.detector.flagsChanged(UInt(e.modifierFlags.rawValue) & Shortcut.mask, at: e.timestamp) { self.onDoubleTap() }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: handle) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown], handler: { handle($0); return $0 }) { monitors.append(l) }
    }
}
