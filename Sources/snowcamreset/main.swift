import AppKit
import CoreGraphics
import Foundation

let syntheticMarker: Int64 = 0x534E4F57

struct Config {
    var keyCode: Int64 = 50
    var appFilter: [String] = ["wine", "crossover", "whisky", "snowrunner", "gptk"]
    var yLimit: Double? = nil
    var step: Double = 25
    var stepDelay: useconds_t = 2000
    var verbose = false

    static func parse(_ args: [String]) -> Config {
        var c = Config()
        var i = 1
        func next() -> String {
            i += 1
            guard i < args.count else { usage(exit: 1) }
            return args[i]
        }
        while i < args.count {
            switch args[i] {
            case "--key": c.keyCode = Int64(next()) ?? c.keyCode
            case "--app": c.appFilter = next().lowercased().split(separator: ",").map(String.init)
            case "--any-app": c.appFilter = []
            case "--y-limit": c.yLimit = Double(next())
            case "--step": c.step = max(1, Double(next()) ?? c.step)
            case "--step-delay-ms": c.stepDelay = useconds_t((Double(next()) ?? 2) * 1000)
            case "-v", "--verbose": c.verbose = true
            case "-h", "--help": usage(exit: 0)
            default:
                FileHandle.standardError.write("unknown option: \(args[i])\n".data(using: .utf8)!)
                usage(exit: 1)
            }
            i += 1
        }
        return c
    }
}

func usage(exit code: Int32) -> Never {
    print("""
    usage: snowcamreset [options]

      --key <keycode>        hotkey virtual keycode (default 50 = `)
      --app <a,b,...>        only track when frontmost app name/bundle contains one of these
                             (default: wine,crossover,whisky,snowrunner,gptk)
      --any-app              track in every app
      --y-limit <n>          clamp vertical offset to ±n (match game pitch limit)
      --step <n>             delta per synthetic event (default 25)
      --step-delay-ms <ms>   delay between synthetic events (default 2)
      -v, --verbose          log offsets

    hotkey           recenter view
    shift + hotkey   mark current view as center
    """)
    exit(code)
}

final class Tracker {
    let config: Config
    private let lock = NSLock()
    private var dx: Double = 0
    private var dy: Double = 0
    private var recentering = false
    private(set) var gameFocused = false
    var tap: CFMachPort?

    init(config: Config) {
        self.config = config
        updateFocus(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.updateFocus(app)
        }
    }

    private func updateFocus(_ app: NSRunningApplication?) {
        if config.appFilter.isEmpty {
            gameFocused = true
            return
        }
        let ids = [app?.localizedName, app?.bundleIdentifier, app?.executableURL?.lastPathComponent]
            .compactMap { $0?.lowercased() }
        gameFocused = ids.contains { id in config.appFilter.contains { id.contains($0) } }
        log("focus: \(app?.localizedName ?? "?") tracking=\(gameFocused)")
    }

    func log(_ s: String) {
        if config.verbose { print(s) }
    }

    func add(_ x: Double, _ y: Double) {
        lock.lock()
        dx += x
        dy += y
        if let lim = config.yLimit { dy = min(max(dy, -lim), lim) }
        lock.unlock()
    }

    func markCenter() {
        lock.lock()
        dx = 0
        dy = 0
        lock.unlock()
        log("center marked")
    }

    func recenter() {
        lock.lock()
        if recentering {
            lock.unlock()
            return
        }
        recentering = true
        lock.unlock()

        DispatchQueue.global(qos: .userInteractive).async { [self] in
            defer {
                lock.lock()
                recentering = false
                lock.unlock()
            }
            let source = CGEventSource(stateID: .hidSystemState)
            while true {
                lock.lock()
                let mx = -dx, my = -dy
                let sx = mx.magnitude < config.step ? mx : (mx < 0 ? -config.step : config.step)
                let sy = my.magnitude < config.step ? my : (my < 0 ? -config.step : config.step)
                let ix = sx.rounded(.towardZero), iy = sy.rounded(.towardZero)
                if ix == 0 && iy == 0 {
                    dx = 0
                    dy = 0
                    lock.unlock()
                    break
                }
                dx += ix
                dy += iy
                lock.unlock()
                postMove(source: source, dx: Int64(ix), dy: Int64(iy))
                usleep(config.stepDelay)
            }
            log("recentered")
        }
    }

    private func postMove(source: CGEventSource?, dx: Int64, dy: Int64) {
        let pos = CGEvent(source: nil)?.location ?? .zero
        guard let ev = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                               mouseCursorPosition: pos, mouseButton: .left) else { return }
        ev.setIntegerValueField(.mouseEventDeltaX, value: dx)
        ev.setIntegerValueField(.mouseEventDeltaY, value: dy)
        ev.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
        ev.post(tap: .cghidEventTap)
    }
}

let moveTypes: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]

func handle(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent, refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let tracker = Unmanaged<Tracker>.fromOpaque(refcon!).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = tracker.tap { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(event)
    }

    if event.getIntegerValueField(.eventSourceUserData) == syntheticMarker {
        return Unmanaged.passUnretained(event)
    }

    if moveTypes.contains(type) {
        if tracker.gameFocused {
            tracker.add(Double(event.getIntegerValueField(.mouseEventDeltaX)),
                        Double(event.getIntegerValueField(.mouseEventDeltaY)))
        }
        return Unmanaged.passUnretained(event)
    }

    if (type == .keyDown || type == .keyUp),
       tracker.gameFocused,
       event.getIntegerValueField(.keyboardEventKeycode) == tracker.config.keyCode {
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            if event.flags.contains(.maskShift) {
                tracker.markCenter()
            } else {
                tracker.recenter()
            }
        }
        return nil
    }

    return Unmanaged.passUnretained(event)
}

let config = Config.parse(CommandLine.arguments)

let trusted = AXIsProcessTrustedWithOptions(
    [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
if !trusted {
    print("grant Accessibility access to this terminal/binary in System Settings > Privacy & Security, then rerun")
}

let tracker = Tracker(config: config)

let types = moveTypes + [.keyDown, .keyUp]
let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }

guard let tap = CGEvent.tapCreate(
    tap: .cgSessionEventTap,
    place: .headInsertEventTap,
    options: .defaultTap,
    eventsOfInterest: mask,
    callback: handle,
    userInfo: Unmanaged.passUnretained(tracker).toOpaque()
) else {
    print("failed to create event tap (missing Accessibility / Input Monitoring permission?)")
    exit(1)
}
tracker.tap = tap

let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)

print("snowcamreset running: keycode \(config.keyCode) recenters, shift+key marks center. ctrl+c to quit")
NSApplication.shared.setActivationPolicy(.prohibited)
NSApplication.shared.run()
