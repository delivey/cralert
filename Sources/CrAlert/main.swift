import AppKit
import AVFoundation
import SwiftUI

if CommandLine.arguments.contains("--selftest") {
    selfTest()
    precondition((try? AVAudioPlayer(data: Sound.firedData))?.duration ?? 0 > 0.5, "fired sound")
    precondition((try? AVAudioPlayer(data: Sound.resolvedData))?.duration ?? 0 > 0.5, "resolved sound")
    exit(0)
}

#if DEV
if let i = CommandLine.arguments.firstIndex(of: "--screenshots"), i + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated { screenshots(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])) }
    exit(0)
}
#endif

/// Borderless panels can't take keyboard focus by default; settings needs it.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
    /// Drops the SwiftUI tree while hidden, so it takes no memory and no updates.
    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        contentView = nil
    }
}

/// Lets a click land on a toast while another app is active.
final class FirstClickHost<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

func floatingPanel(_ size: NSSize) -> KeyPanel {
    let p = KeyPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                     backing: .buffered, defer: false)
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.level = .statusBar
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    p.appearance = NSAppearance(named: .darkAqua)
    return p
}

/// Puts a view on blurred desktop glass with rounded corners, for the floating panels.
func glass(_ view: NSView, size: NSSize, radius: CGFloat = 12) -> NSView {
    let fx = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
    fx.material = .hudWindow
    fx.blendingMode = .behindWindow
    fx.state = .active
    let mask = NSImage(size: NSSize(width: 2 * radius + 1, height: 2 * radius + 1), flipped: false) { rect in
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        return true
    }
    mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    mask.resizingMode = .stretch
    fx.maskImage = mask
    view.frame = fx.bounds
    view.autoresizingMask = [.width, .height]
    fx.addSubview(view)
    return fx
}

/// Synthesized at launch, so there are no sound files to ship.
enum Sound {
    /// Glassy two-tone bell, twice: urgent without being harsh.
    static let firedData = render(notes: [(0, 659.25), (0.14, 523.25), (0.42, 659.25), (0.56, 523.25)],
                                  decay: 0.22, partials: [(1, 1), (2.76, 0.22), (5.4, 0.06)])
    /// Soft rising C major arpeggio.
    static let resolvedData = render(notes: [(0, 523.25), (0.08, 659.25), (0.16, 783.99), (0.24, 1046.5)],
                                     decay: 0.45, partials: [(1, 1), (2, 0.16), (3, 0.05)])
    private static var playing: [AVAudioPlayer] = []

    static func fired() { play(firedData) }
    static func resolved() { play(resolvedData) }

    private static func play(_ data: Data) {
        guard let p = try? AVAudioPlayer(data: data) else { return }
        playing.removeAll { !$0.isPlaying }
        playing.append(p)
        p.play()
    }

    /// Mono 16-bit WAV: each note is a sum of decaying partials with a 4 ms attack.
    static func render(notes: [(start: Double, freq: Double)], decay: Double, partials: [(mult: Double, amp: Double)]) -> Data {
        let rate = 44100.0
        var buf = [Float](repeating: 0, count: Int(((notes.map(\.start).max() ?? 0) + decay * 7) * rate))
        for note in notes {
            let first = Int(note.start * rate)
            for i in 0..<(buf.count - first) {
                let t = Double(i) / rate
                var v = 0.0
                for p in partials {
                    // Higher partials die faster, which is what makes it sound like a bell.
                    v += p.amp * sin(2 * .pi * note.freq * p.mult * t) * exp(-t * p.mult / decay)
                }
                buf[first + i] += Float(v * min(1, t / 0.004))
            }
        }
        let peak = max(buf.map(abs).max() ?? 1, 0.0001)
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + buf.count * 2))
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(44100); u32(88200); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(buf.count * 2))
        for x in buf { u16(UInt16(bitPattern: Int16(x / peak * 0.7 * 32767))) }
        return d
    }
}

@MainActor final class ToastCenter {
    private var toasts: [(key: String, panel: NSPanel)] = []
    var onClick: () -> Void = {}
    var seconds: () -> Int = { 10 }

    func fired(_ alerts: [FiringAlert]) {
        guard alerts.count <= 3 else {
            let worst = alerts.min { severityRank($0.severity) < severityRank($1.severity) }!.severity
            show("batch", fired: true, severity: worst, title: "\(alerts.count) alerts firing",
                 subtitle: alerts.map(\.name).joined(separator: ", "))
            return
        }
        for a in alerts {
            show(a.id, fired: true, severity: a.severity, title: a.name,
                 subtitle: a.summary.isEmpty ? a.whereList.joined(separator: ", ") : a.summary)
        }
    }

    func resolved(_ alerts: [FiringAlert]) {
        for a in alerts { dismiss(a.id) }
        guard alerts.count <= 3 else {
            show("ok-batch", fired: false, title: "\(alerts.count) alerts resolved",
                 subtitle: alerts.map(\.name).joined(separator: ", "))
            return
        }
        for a in alerts {
            show("ok-" + a.id, fired: false, title: a.name, subtitle: "Resolved after \(duration(Date().timeIntervalSince(a.since)))")
        }
    }

    /// Every toast leaves after the configured time, or sooner when clicked, closed or resolved.
    private func show(_ key: String, fired: Bool, severity: String = "critical", title: String, subtitle: String) {
        dismiss(key)
        let host = FirstClickHost(rootView: ToastView(
            fired: fired, severity: severity, title: title, subtitle: subtitle,
            onTap: { [weak self] in self?.dismiss(key); self?.onClick() },
            onClose: { [weak self] in self?.dismiss(key) }))
        let p = floatingPanel(host.fittingSize)
        p.contentView = glass(host, size: host.fittingSize)
        p.alphaValue = 0
        toasts.insert((key, p), at: 0)
        layout()
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds())) { [weak self] in self?.dismiss(key) }
    }

    private func dismiss(_ key: String) {
        guard let i = toasts.firstIndex(where: { $0.key == key }) else { return }
        let p = toasts.remove(at: i).panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            p.animator().alphaValue = 0
        }, completionHandler: { p.orderOut(nil) })
        layout()
    }

    /// Stacks toasts down from the top-right corner; new ones slide in from the right.
    private func layout() {
        guard let screen = NSScreen.main?.visibleFrame else { return }
        var y = screen.maxY - 10
        for (_, p) in toasts {
            y -= p.frame.height
            let target = NSRect(x: screen.maxX - p.frame.width - 10, y: y, width: p.frame.width, height: p.frame.height)
            if !p.isVisible {
                p.setFrame(target.offsetBy(dx: 60, dy: 0), display: false)
                p.orderFrontRegardless()
            }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                p.animator().setFrame(target, display: true)
                p.animator().alphaValue = 1
            }
            y -= 8
        }
    }
}

/// The app icon's bell, star and clapper, traced in its 1254 px space (y down).
func iconPath() -> NSBezierPath {
    let p = NSBezierPath()
    func P(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x, y: y) }
    // Bell, clockwise from the bottom-left of the rim.
    p.move(to: P(340, 840))
    p.line(to: P(865, 840))
    p.curve(to: P(898, 800), controlPoint1: P(892, 840), controlPoint2: P(902, 822))
    p.curve(to: P(818, 670), controlPoint1: P(880, 760), controlPoint2: P(828, 720))
    p.curve(to: P(778, 520), controlPoint1: P(805, 600), controlPoint2: P(800, 550))
    p.curve(to: P(684, 452), controlPoint1: P(752, 482), controlPoint2: P(700, 470))
    p.curve(to: P(746, 378), controlPoint1: P(690, 420), controlPoint2: P(720, 392))
    p.curve(to: P(590, 326), controlPoint1: P(720, 330), controlPoint2: P(650, 318))
    p.curve(to: P(408, 480), controlPoint1: P(480, 340), controlPoint2: P(415, 400))
    p.curve(to: P(378, 700), controlPoint1: P(402, 560), controlPoint2: P(398, 650))
    p.curve(to: P(306, 798), controlPoint1: P(358, 748), controlPoint2: P(306, 760))
    p.curve(to: P(340, 840), controlPoint1: P(306, 826), controlPoint2: P(318, 840))
    p.close()
    // Clapper.
    p.move(to: P(497, 872))
    p.line(to: P(715, 872))
    p.curve(to: P(606, 970), controlPoint1: P(715, 930), controlPoint2: P(665, 970))
    p.curve(to: P(497, 872), controlPoint1: P(547, 970), controlPoint2: P(497, 930))
    p.close()
    // Four-point star.
    let c = P(858, 428)
    let tips = [P(877, 258), P(1003, 420), P(842, 590), P(717, 437)]
    p.move(to: tips[0])
    for i in 0..<4 {
        let a = tips[i], b = tips[(i + 1) % 4]
        let k = P(c.x + 0.2 * (a.x + b.x - 2 * c.x), c.y + 0.2 * (a.y + b.y - 2 * c.y))
        p.curve(to: b, controlPoint1: k, controlPoint2: k)
    }
    p.close()
    return p
}

/// Menu bar template image; dimmed when Grafana can't be reached.
func menuIcon(side: CGFloat = 18, alpha: CGFloat = 1) -> NSImage {
    let img = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
        let s = side * 0.94 / 712  // the art spans 698 x 712
        let t = AffineTransform(translationByX: (side - 698 * s) / 2 - 305 * s, byY: (side - 712 * s) / 2 - 258 * s)
        var m = AffineTransform(scaleByX: s, byY: s); m.append(t)
        let p = iconPath(); p.transform(using: m)
        NSColor.black.withAlphaComponent(alpha).setFill()
        p.fill()
        return true
    }
    img.isTemplate = true
    img.accessibilityDescription = "Cralert"
    return img
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = AlertStore()
    let toasts = ToastCenter()
    var item: NSStatusItem!
    let panel = floatingPanel(NSSize(width: 380, height: 42))

    // Built on open and freed on close, so a closed window costs nothing.
    var window: NSWindow?

    func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Cralert"
        w.delegate = self
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 760, height: 500)
        w.appearance = NSAppearance(named: .darkAqua)
        w.isOpaque = false
        w.backgroundColor = .clear
        let glass = NSVisualEffectView()
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        let host = NSHostingView(rootView: MainView(store: store))
        host.sizingOptions = []
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.addSubview(host)
        w.contentView = glass
        w.center()
        w.setFrameAutosaveName("main")
        return w
    }

    func windowWillClose(_ n: Notification) {
        DispatchQueue.main.async { self.window = nil }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = "Cralert"

        toasts.onClick = { [weak self] in
            self?.store.tab = .firing
            self?.showWindow()
        }
        store.openApp = { [weak self] in self?.showWindow() }
        toasts.seconds = { [weak self] in self?.store.config.popupSeconds ?? 10 }
        store.onFired = { [weak self] in
            self?.toasts.fired($0)
            if self?.store.config.fireSound == true { Sound.fired() }
        }
        store.onResolved = { [weak self] in
            self?.toasts.resolved($0)
            if self?.store.config.resolveSound == true { Sound.resolved() }
        }
        store.onUpdate = { [weak self] in self?.updateIcon() }

        // A click in any other app closes the panel, like a menu.
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.panel.isVisible == true { self?.panel.orderOut(nil) }
            }
        }

        NSApp.mainMenu = mainMenu()
        updateIcon()
        if store.token.isEmpty { store.tab = .settings }
        store.start()
        showWindow()
    }

    /// Clicking the Dock icon brings the window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func showWindow() {
        if panel.isVisible { panel.orderOut(nil) }
        let w = window ?? makeWindow()
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Without an Edit menu, Cmd+V does not paste into text fields.
    func mainMenu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let item = NSMenuItem()
            item.submenu = NSMenu(title: title)
            for (t, sel, key) in items { item.submenu!.addItem(withTitle: t, action: sel, keyEquivalent: key) }
            menu.addItem(item)
        }
        add("Cralert", [("Quit Cralert", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"),
                     ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                     ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        add("Window", [("Close", #selector(NSWindow.performClose(_:)), "w"),
                       ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        return menu
    }

    @objc func toggle() {
        if panel.isVisible { panel.orderOut(nil) } else { showPanel() }
    }

    func showPanel() {
        guard let button = item.button, let window = button.window else { return }
        let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = window.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
        let host = FirstClickHost(rootView: RootView(store: store) { [weak self] in self?.fitPanel($0) })
        let size = host.fittingSize
        let x = min(max(icon.midX - size.width / 2, screen.minX + 8), screen.maxX - size.width - 8)
        panel.setFrame(NSRect(x: x, y: icon.minY - size.height - 6, width: size.width, height: size.height), display: false)
        panel.contentView = glass(host, size: size)
        panel.makeKeyAndOrderFront(nil)
        Task { await store.refresh() }
    }

    /// The panel fits its content and grows down from the menu bar as alerts come and go.
    func fitPanel(_ size: CGSize) {
        let f = panel.frame
        guard panel.isVisible, size.height > 0, abs(f.height - size.height) > 0.5 else { return }
        panel.setFrame(NSRect(x: f.minX, y: f.maxY - size.height, width: f.width, height: size.height), display: true)
    }

    func updateIcon() {
        guard let button = item.button else { return }
        let critical = store.criticalCount
        button.image = menuIcon(alpha: store.error != nil ? 0.4 : 1)
        button.attributedTitle = critical > 0
            ? NSAttributedString(string: " \(critical)", attributes: [
                .foregroundColor: NSColor.systemRed,
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
            ])
            : NSAttributedString()
    }
}

#if DEV
/// `CrAlert --screenshots DIR`: README images from mock data, a fake URL and token, saving nothing.
@MainActor func screenshots(to dir: URL) {
    _ = NSApplication.shared
    Config.persist = false
    let store = AlertStore()
    store.config = Config(grafanaURL: "https://grafana.example.com",
                          hiddenLabels: "component=noisy-service\nwatchdog=heartbeat")
    store.token = "glsa_example_token"
    store.devMode = true
    store.mockReset()
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))

    func shot<V: View>(_ name: String, _ size: NSSize, _ view: V) {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = NSRect(origin: .zero, size: size)
        let w = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = .clear
        w.isOpaque = false
        w.contentView = host
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: dir.appending(path: "\(name).png"))
    }

    // A flat stand-in for the desktop that the real window blurs.
    let desk = Color(red: 0.05, green: 0.05, blue: 0.08)
    func window(_ tab: Tab) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return MainView(store: store)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 8) {
                    ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                             Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) { Circle().fill($0).frame(width: 12, height: 12) }
                }
                .padding(.leading, 20).padding(.top, 20)
            }
            .background(desk).clipShape(shape).overlay(shape.strokeBorder(.white.opacity(0.1)))
            .onAppear { store.tab = tab }
    }
    for tab in Tab.allCases { shot(tab.rawValue, NSSize(width: 1000, height: 640), window(tab)) }

    let menuBar = HStack(spacing: 16) {
        Spacer()
        HStack(spacing: 4) {
            Image(nsImage: menuIcon()).renderingMode(.template)
            Text("\(store.criticalCount)").font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundStyle(.red)
        }
        Image(systemName: "wifi")
        Image(systemName: "battery.75percent")
        Text("Sun 14:32").font(.system(size: 13, weight: .medium))
    }
    .foregroundStyle(.white).padding(.horizontal, 14).frame(height: 26).background(Color.white.opacity(0.06))
    shot("menu-bar", NSSize(width: 520, height: 350), VStack(alignment: .trailing, spacing: 6) {
        menuBar
        RootView(store: store).padding(.trailing, 70)
        Spacer(minLength: 0)
    }.background(desk))

    let sample = { (f: Bool, sev: String, title: String, sub: String) in
        ToastView(fired: f, severity: sev, title: title, subtitle: sub, onTap: {}, onClose: {})
    }
    shot("popups", NSSize(width: 380, height: 190), VStack(spacing: 10) {
        sample(true, "critical", "Database disk above 90%", "db-primary-1 has 6% disk left")
        sample(false, "critical", "API p99 latency above 1s", "Resolved after 14m")
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(desk))
}
#endif

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
