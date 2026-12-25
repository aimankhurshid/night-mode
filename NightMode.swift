// Closed Lid: opening the app switches it on or off. While it is on, the Mac stays awake with the lid closed. Nothing changes while the lid is
// open; closing the lid turns the screen, the keyboard light and the sound off, opening it puts them back as they were.  --status prints the state.
import SwiftUI
import AppKit
import IOKit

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
    static func setKeys(_ b: Float) { if let k = board { _ = keys!.set(b, k); Thread.sleep(forTimeInterval: 0.3) } }
    static func setKeysAuto(_ e: Bool) { if let k = board { _ = keys!.setAuto(e, k); Thread.sleep(forTimeInterval: 0.3) } }
    static var lidClosed: Bool {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain")); defer { IOObjectRelease(s) }
        return IORegistryEntryCreateCFProperty(s, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
    }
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
    static func mute(_ on: Bool) { run("/usr/bin/osascript", "-e", "set volume \(on ? "with" : "without") output muted") }
    /// Older versions switched light and sound off at once and set a timer for 8:00. If that timer is still there, undo both.
    static func removeOldTimer() {
        guard FileManager.default.fileExists(atPath: plist) else { return }
        run("/bin/launchctl", "bootout", "gui/\(getuid())/\(label)"); try? FileManager.default.removeItem(atPath: plist)
        run("/usr/bin/osascript", "-e", "set volume output volume 30 alert volume 100", "-e", "set volume without output muted"); setKeys(0.5)
    }
}

/// How the lights and the sound were while the lid was open.
struct Look: Codable, Equatable {
    var screen: Float, screenAuto: Bool, keys: Float, keysAuto: Bool, muted: Bool
    static func now(muted: Bool) -> Look { Look(screen: Mac.screen, screenAuto: Mac.screenAuto, keys: Mac.keyLevel, keysAuto: Mac.keyAuto, muted: muted) }
    static func dark() { Mac.screenAuto = false; Mac.setKeysAuto(false); Mac.mute(true); Mac.setKeys(0); Mac.screen = 0 }
    func restore() {
        if screen >= 0 { Mac.screen = max(screen, 0.1) }
        Mac.screenAuto = screenAuto; if keys >= 0 { Mac.setKeys(keys) }; Mac.setKeysAuto(keysAuto); Mac.mute(muted)
    }
    /// Kept on disk while the lid is closed, so that nothing is lost if the app ends in between.
    static var saved: Look? {
        get { UserDefaults.standard.data(forKey: "look").flatMap { try? JSONDecoder().decode(Look.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "look") }
    }
}

/// Runs while Closed Lid is on: looks at the lid every second.
final class Lid {
    let q = DispatchQueue(label: "lid"); var t: DispatchSourceTimer?, open: Look?, nap: NSObjectProtocol?
    func start() {
        guard t == nil else { return }
        nap = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "watches the lid")
        let x = DispatchSource.makeTimerSource(queue: q); x.schedule(deadline: .now(), repeating: 1); x.setEventHandler { [weak self] in self?.look() }
        x.resume(); t = x
    }
    func look() {
        let closed = Mac.lidClosed
        if closed, Look.saved == nil { var l = open ?? Look.now(muted: false); l.muted = Mac.muted; Look.saved = l; Look.dark() }
        else if !closed, let l = Look.saved { Thread.sleep(forTimeInterval: 1.5); l.restore(); Look.saved = nil }
        else if !closed { open = Look.now(muted: false) }  // the sound is asked for only when the lid closes: that needs a process of its own
    }
    func stop() {
        t?.cancel(); t = nil; if let n = nap { ProcessInfo.processInfo.endActivity(n); nap = nil }
        q.sync { if let l = Look.saved { l.restore(); Look.saved = nil } }
    }
}

struct Step: Identifiable { let id: Int; let name: String; let work: () -> Bool; let hint: String; var state = 0 }  // 0 waits, 1 runs, 2 done, 3 failed, 4 only a warning

final class Model: ObservableObject {
    @Published var steps: [Step] = []
    @Published var title = "Closed Lid"
    @Published var note = ""
    @Published var busy = false
    @Published var failed = false
    var last = true
    let lid = Lid()
    var done: (Bool) -> Void = { _ in }

    func run(_ on: Bool) {
        guard !busy else { return }
        busy = true; failed = false; last = on; note = ""
        title = on ? "Turning Closed Lid on" : "Turning Closed Lid off"
        let s: [(String, () -> Bool, String)] = on ? [
            ("Charger connected", { Mac.charging }, "On battery: plug in the charger"),
            ("Stay awake with the lid closed", { Mac.setSleepOff(true) }, "Needs your Mac password"),
            ("Light and sound go off when the lid closes", { Mac.removeOldTimer(); self.lid.start(); return true }, ""),
        ] : [
            ("Normal sleep back on", { Mac.setSleepOff(false) }, "Needs your Mac password"),
            ("Light and sound as before", { self.lid.stop(); Mac.removeOldTimer(); return true }, ""),
        ]
        steps = s.enumerated().map { Step(id: $0.offset, name: $0.element.0, work: $0.element.1, hint: $0.element.2) }
        DispatchQueue.global().async {
            for i in self.steps.indices {
                DispatchQueue.main.sync { self.steps[i].state = 1 }
                let t = Date(), ok = self.steps[i].work()
                Thread.sleep(forTimeInterval: max(0, 0.7 - Date().timeIntervalSince(t)))
                DispatchQueue.main.sync { self.steps[i].state = ok ? 2 : on && i == 0 ? 4 : 3 }
            }
            DispatchQueue.main.sync {
                let bad = self.steps.filter { $0.state == 3 }.count
                self.title = bad == 0 ? (on ? "Closed Lid is on" : "Closed Lid is off") : "\(bad) step\(bad == 1 ? "" : "s") not done"
                self.note = (on ? "You can close the lid now. Keep the Mac on a hard, open surface.\n" : "") + "To turn it \(on ? "off" : "on"), open Closed Lid again."
                self.failed = bad > 0
                self.busy = false
                if bad == 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if !self.busy && !self.failed && self.last == on { self.done(on) } } }
            }
        }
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
                        case 4: Image(systemName: "exclamationmark.circle.fill").foregroundColor(.orange)
                        default: Image(systemName: "circle").foregroundColor(.secondary)
                        }
                    }.frame(width: 20, height: 20)
                    Text(s.name).foregroundColor(s.state == 0 ? .secondary : .primary)
                    Spacer()
                    if s.state > 2 { Text(s.hint).font(.callout).foregroundColor(s.state == 3 ? .red : .orange) }
                }
            }
            if !m.note.isEmpty { Text(m.note).font(.callout).foregroundColor(.secondary).fixedSize(horizontal: false, vertical: true) }
            if m.failed {
                HStack { Spacer(); Button("Try again") { m.run(m.last) }.keyboardShortcut(.defaultAction) }
            }
        }.padding(22).frame(width: 500)
    }
}

final class App: NSObject, NSApplicationDelegate {
    let m = Model(); var w: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Closed Lid"; w.isReleasedWhenClosed = false
        w.contentViewController = NSHostingController(rootView: Main(m: m))
        m.done = { on in if on { self.w.orderOut(nil); NSApp.setActivationPolicy(.accessory) } else { NSApp.terminate(nil) } }  // on: goes on without a window
        toggle()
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
    func toggle() {
        NSApp.setActivationPolicy(.regular); w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        m.run(!Mac.sleepOff)
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { toggle(); return false }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { !m.busy && !Mac.sleepOff }
    /// Quit, log out or shut down while it is on: put everything back, so that the Mac does not stay awake unseen.
    func applicationWillTerminate(_ n: Notification) {
        m.lid.stop()
        if m.last && Mac.sleepOff { Mac.run("/usr/bin/sudo", "-n", "/usr/bin/pmset", "disablesleep", "0") }
    }
}

@main enum Start {
    static let delegate = App()  // kept here: the app itself holds it only weakly
    static func main() {
        let a = CommandLine.arguments
        if a.contains("--status") {
            print("awake \(Mac.sleepOff) lid closed \(Mac.lidClosed) charging \(Mac.charging) \(Look.now(muted: Mac.muted)); opening the app now turns Closed Lid \(Mac.sleepOff ? "off" : "on")"); return
        }
        let app = NSApplication.shared; app.delegate = delegate; app.setActivationPolicy(.regular); app.run()
    }
}
