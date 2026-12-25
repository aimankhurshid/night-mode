// Closed Lid: one tap puts this Mac into its night-work state and shows every step (spinner, then tick or cross).
// NightMode --morning : only the keyboard light to 50%, then the one-time timer removes itself.  NightMode --status : print the state.
import SwiftUI
import AppKit

@objc protocol KeyLight {
    @objc(copyKeyboardBacklightIDs) func ids() -> NSArray
    @objc(brightnessForKeyboard:) func level(_ k: UInt64) -> Float
    @objc(setBrightness:forKeyboard:) func set(_ b: Float, _ k: UInt64) -> Bool
    @objc(isAutoBrightnessEnabledForKeyboard:) func auto(_ k: UInt64) -> Bool
    @objc(enableAutoBrightness:forKeyboard:) func setAuto(_ e: Bool, _ k: UInt64) -> Bool
}

enum Mac {
    static let label = "com.gridguard.keylight"
    static let plist = NSHomeDirectory() + "/Library/LaunchAgents/com.gridguard.keylight.plist"
    static let ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    static let keys: KeyLight? = {
        Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")?.load()
        guard let c = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        return unsafeBitCast(c.init(), to: KeyLight.self)
    }()
    static let board: UInt64? = (keys?.ids().firstObject as? NSNumber)?.uint64Value

    @discardableResult static func run(_ exe: String, _ args: String...) -> (Int32, String) {
        let p = Process(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args; p.standardOutput = o; p.standardError = o
        do { try p.run() } catch { return (-1, "\(error)") }
        let d = o.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self))
    }
    static func f<T>(_ name: String, _ t: T.Type) -> T? { dlsym(ds, name).map { unsafeBitCast($0, to: T.self) } }
    static var screen: Float {
        get { var b: Float = -1; _ = f("DisplayServicesGetBrightness", (@convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32).self)?(CGMainDisplayID(), &b); return b }
        set { _ = f("DisplayServicesSetBrightness", (@convention(c) (UInt32, Float) -> Int32).self)?(CGMainDisplayID(), newValue) }
    }
    static var screenAuto: Bool {
        get { var b = false; _ = f("DisplayServicesAmbientLightCompensationEnabled", (@convention(c) (UInt32, UnsafeMutablePointer<Bool>) -> Int32).self)?(CGMainDisplayID(), &b); return b }
        set { _ = f("DisplayServicesEnableAmbientLightCompensation", (@convention(c) (UInt32, Bool) -> Int32).self)?(CGMainDisplayID(), newValue) }
    }
    static var keyLevel: Float { board.map { keys!.level($0) } ?? -1 }
    static var keyAuto: Bool { board.map { keys!.auto($0) } ?? false }
    static func setKeys(_ b: Float) { if let k = board { _ = keys!.set(b, k); Thread.sleep(forTimeInterval: 1.5) } }
    static func setKeysAuto(_ e: Bool) { if let k = board { _ = keys!.setAuto(e, k); Thread.sleep(forTimeInterval: 1) } }
    static var sleepOff: Bool {
        run("/usr/bin/pmset", "-g").1.split(separator: "\n").contains { $0.contains("SleepDisabled") && $0.hasSuffix("1") }
    }
    /// Asks for the password once only: macOS shows its own window (this program never sees the password), and the same step
    /// stores a rule that lets this user run exactly these two commands without a password. Undo: sudo rm /etc/sudoers.d/closed-lid
    static func setSleepOff(_ on: Bool) -> Bool {
        if sleepOff == on { return true }
        let set = "/usr/bin/pmset disablesleep "
        run("/usr/bin/sudo", "-n", "/usr/bin/pmset", "disablesleep", on ? "1" : "0")
        if sleepOff == on { return true }
        var script = set + (on ? "1" : "0")
        let user = NSUserName()
        if user.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil {
            script += "; t=$(/usr/bin/mktemp /private/tmp/closedlid.XXXXXX) && echo '\(user) ALL=(root) NOPASSWD: \(set)0, \(set)1' > $t"
                + " && /usr/sbin/visudo -cf $t && /usr/bin/install -o root -g wheel -m 0440 $t /etc/sudoers.d/closed-lid; /bin/rm -f $t"
        }
        run("/usr/bin/osascript", "-e", "do shell script \"\(script)\" with administrator privileges")
        return sleepOff == on
    }
    static var charging: Bool { run("/usr/bin/pmset", "-g", "batt").1.contains("AC Power") }
    static var muted: Bool { run("/usr/bin/osascript", "-e", "output muted of (get volume settings)").1.hasPrefix("true") }
    static func mute(_ on: Bool) {
        run("/usr/bin/osascript", "-e", on ? "set volume output volume 0 alert volume 0" : "set volume output volume 30 alert volume 100",
            "-e", "set volume \(on ? "with" : "without") output muted")
    }
    static var timerOn: Bool { run("/bin/launchctl", "print", "gui/\(getuid())/\(label)").0 == 0 }
    static func timer(_ on: Bool) -> Bool {
        run("/bin/launchctl", "bootout", "gui/\(getuid())/\(label)")
        try? FileManager.default.removeItem(atPath: plist)
        guard on else { return !timerOn }
        let d: [String: Any] = ["Label": label, "ProgramArguments": [Bundle.main.executablePath!, "--morning"], "StartCalendarInterval": ["Hour": 8, "Minute": 0]]
        guard let x = try? PropertyListSerialization.data(fromPropertyList: d, format: .xml, options: 0), (try? x.write(to: URL(fileURLWithPath: plist))) != nil else { return false }
        for _ in 0..<5 { if run("/bin/launchctl", "bootstrap", "gui/\(getuid())", plist).0 == 0 { break }; Thread.sleep(forTimeInterval: 0.5) }
        return timerOn
    }
}

struct Step: Identifiable { let id: Int; let name: String; let work: () -> Bool; let hint: String; var state = 0 }  // 0 waits, 1 runs, 2 done, 3 failed

final class Model: ObservableObject {
    @Published var steps: [Step] = []
    @Published var title = "Closed Lid"
    @Published var note = ""
    @Published var busy = false
    @Published var count = 0
    @Published var failed = false
    var stopDim = false, last = true

    func run(_ on: Bool) {
        guard !busy else { return }
        busy = true; failed = false; last = on; stopDim = false; note = ""
        title = on ? "Turning Closed Lid on" : "Turning Closed Lid off"
        let s: [(String, () -> Bool, String)] = on ? [
            ("Charger connected", { Mac.charging }, "Plug in the charger"),
            ("Stay awake, also with the lid closed", { Mac.setSleepOff(true) }, "Needs your Mac password"),
            ("Sound muted, alarms too", { Mac.mute(true); return Mac.muted }, "Mute by hand"),
            ("Automatic screen brightness off", { Mac.screenAuto = false; Thread.sleep(forTimeInterval: 0.5); return !Mac.screenAuto }, "Open the lid and try again"),
            ("Automatic keyboard light off", { Mac.setKeysAuto(false); return !Mac.keyAuto }, "Try again"),
            ("Keyboard light off", { Mac.setKeys(0); return Mac.keyLevel >= 0 && Mac.keyLevel < 0.01 }, "Try again"),
            ("Keyboard light on again at 8:00", { Mac.timer(true) }, "Timer not set"),
            ("Screen dark", { self.dim() }, "Left on"),
        ] : [
            ("Screen light 50%", { Mac.screen = 0.5; Thread.sleep(forTimeInterval: 0.5); return Mac.screen > 0.4 }, "Use the F2 key"),
            ("Normal sleep back on", { Mac.setSleepOff(false) }, "Needs your Mac password"),
            ("Sound on, 30%", { Mac.mute(false); return !Mac.muted }, "Use the volume key"),
            ("Keyboard light 50%", { Mac.setKeys(0.5); return Mac.keyLevel > 0.4 }, "Try again"),
            ("8:00 timer removed", { Mac.timer(false) }, "Try again"),
        ]
        steps = s.enumerated().map { Step(id: $0.offset, name: $0.element.0, work: $0.element.1, hint: $0.element.2) }
        DispatchQueue.global().async {
            for i in self.steps.indices {
                DispatchQueue.main.sync { self.steps[i].state = 1 }
                let t = Date(), ok = self.steps[i].work()
                Thread.sleep(forTimeInterval: max(0, 0.7 - Date().timeIntervalSince(t)))
                DispatchQueue.main.sync { self.steps[i].state = ok ? 2 : 3 }
            }
            DispatchQueue.main.sync {
                let bad = self.steps.filter { $0.state == 3 && !(self.stopDim && $0.name == "Screen dark") }.count
                self.title = bad == 0 ? (on ? "Closed Lid is on" : "Closed Lid is off") : "\(bad) step\(bad == 1 ? "" : "s") not done"
                self.note = (on ? "Keep the Mac on a hard, open surface. " : "") + "To turn it \(on ? "off" : "on"), open Closed Lid again."
                self.failed = bad > 0
                self.busy = false
                if bad == 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if !self.busy && !self.failed { NSApp.terminate(nil) } } }
            }
        }
    }
    private func dim() -> Bool {  // last, with a countdown, so that all ticks can be read first
        for n in stride(from: 6, to: 0, by: -1) {
            if stopDim { break }
            DispatchQueue.main.sync { self.count = n }
            Thread.sleep(forTimeInterval: 1)
        }
        DispatchQueue.main.sync { self.count = 0 }
        if stopDim { return false }
        Mac.screen = 0; Thread.sleep(forTimeInterval: 0.5)
        return Mac.screen >= 0 && Mac.screen < 0.01
    }
}

struct Main: View {
    @ObservedObject var m: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(m.title).font(.title2.bold())
            ForEach(m.steps) { s in
                HStack(spacing: 10) {
                    Group {
                        switch s.state {
                        case 1: ProgressView().controlSize(.small)
                        case 2: Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                        case 3: Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                        default: Image(systemName: "circle").foregroundColor(.secondary)
                        }
                    }.frame(width: 20, height: 20)
                    Text(s.name).foregroundColor(s.state == 0 ? .secondary : .primary)
                    Spacer()
                    if s.state == 3 { Text(s.hint).font(.callout).foregroundColor(.red) }
                    if s.state == 1 && m.count > 0 { Text("in \(m.count) s").monospacedDigit().foregroundColor(.secondary) }
                }
            }
            if !m.note.isEmpty { Text(m.note).font(.callout).foregroundColor(.secondary) }
            if m.count > 0 || m.failed {
                HStack {
                    Spacer()
                    if m.count > 0 { Button("Keep screen on") { m.stopDim = true } }
                    if m.failed { Button("Try again") { m.run(m.last) }.keyboardShortcut(.defaultAction) }
                }
            }
        }.padding(22).frame(width: 440)
    }
}

final class App: NSObject, NSApplicationDelegate {
    let m = Model(); var w: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Closed Lid"; w.isReleasedWhenClosed = false
        w.contentViewController = NSHostingController(rootView: Main(m: m))
        toggle()
        w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { self.w.center() }
        if let p = ProcessInfo.processInfo.environment["NIGHT_SHOTS"] {  // pictures of the window for testing
            var i = 0
            Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { t in
                let v = self.w.contentView!; let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
                v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(p)/shot\(i).png"))
                i += 1; if !self.m.busy { t.invalidate(); NSApp.terminate(nil) }
            }
        }
    }
    /// Opening the app works like a switch: on when Closed Lid is off, off when it is on. "Stay awake" is the sign.
    func toggle() { m.run(!Mac.sleepOff) }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { toggle(); w.makeKeyAndOrderFront(nil); return false }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { !m.busy }
}

@main enum Start {
    static let delegate = App()  // kept here: the app itself holds it only weakly
    static func main() {
        let a = CommandLine.arguments
        if a.contains("--status") {
            print("awake \(Mac.sleepOff) charging \(Mac.charging) muted \(Mac.muted) screen \(Mac.screen) auto \(Mac.screenAuto) keys \(Mac.keyLevel) auto \(Mac.keyAuto) timer \(Mac.timerOn); opening the app now turns Closed Lid \(Mac.sleepOff ? "off" : "on")"); return
        }
        if a.contains("--morning") {
            Mac.setKeys(0.5); try? FileManager.default.removeItem(atPath: Mac.plist)
            Mac.run("/bin/launchctl", "bootout", "gui/\(getuid())/\(Mac.label)"); return
        }
        let app = NSApplication.shared; app.delegate = delegate; app.setActivationPolicy(.regular); app.run()
    }
}
