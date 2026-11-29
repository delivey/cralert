import AppKit
import ServiceManagement
import SwiftUI

private func hex(_ v: UInt32) -> Color {
    Color(red: Double(v >> 16 & 0xff) / 255, green: Double(v >> 8 & 0xff) / 255, blue: Double(v & 0xff) / 255)
}

/// Tern's dark-aurora theme (from Tern.app's own theme and stylesheet).
enum T {
    static let ink = hex(0xf3f3fa)
    static let ink2 = hex(0xc4c4dc)
    static let ink3 = hex(0x8585a3)
    static let ink4 = hex(0x8585a3).opacity(0.3)
    static let base = hex(0x08080e)
    static let panel = hex(0x0f0f1a)
    static let card = hex(0x131320)
    static let tileB = hex(0x0b0b13)
    static let selected = hex(0x1a1a2e)
    static let well = hex(0x1a1a2e).opacity(0.5)
    static let hover = hex(0x1a1a2e).opacity(0.8)
    static let line = hex(0x9a9ad8).opacity(0.1)
    static let edge = Color.white.opacity(0.08)
    static let accent = hex(0xbd00ff)
    static let accentInk = hex(0xcf5cff)
    static let violet = hex(0x9b4dff)
    static let bad = hex(0xff0055)
    static let badBg = hex(0x201015)
    static let warn = hex(0xffcc00)
    static let ok = hex(0x00ff9f)
    static let okBg = hex(0x0b161a)

    static func severity(_ s: String) -> Color { ["critical": bad, "warning": warn][s] ?? violet }
}

func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .monospaced)
}

func duration(_ s: TimeInterval) -> String {
    let m = Int(s / 60)
    if m < 1 { return "<1m" }
    if m < 60 { return "\(m)m" }
    let h = m / 60
    return h < 24 ? "\(h)h \(m % 60)m" : "\(h / 24)d \(h % 24)h"
}

extension Tab {
    var icon: String {
        switch self {
        case .firing: "flame"
        case .history: "clock"
        case .settings: "gearshape"
        }
    }
}

extension AlertStore {
    var statusLine: String {
        if devMode { return "developer mode · mock data" }
        if token.isEmpty { return "not connected" }
        guard let at = updatedAt else { return "connecting…" }
        return "updated \(at.formatted(date: .omitted, time: .standard))"
    }

    var statusText: String {
        if token.isEmpty && !devMode { return "Not connected" }
        if criticalCount > 0 { return "\(criticalCount) critical" }
        if !firing.isEmpty { return "\(firing.count) firing" }
        if error != nil { return "Can't reach Grafana" }
        return "All clear"
    }

    var statusColor: Color {
        if criticalCount > 0 { return T.bad }
        if !firing.isEmpty || error != nil || (token.isEmpty && !devMode) { return T.warn }
        return T.ok
    }

    func count(_ t: Tab) -> Int? {
        switch t {
        case .firing: firing.isEmpty ? nil : firing.count
        case .history, .settings: nil
        }
    }
}

// MARK: - Primitives

struct Dot: View {
    var color: Color
    var body: some View { Circle().fill(color).frame(width: 6, height: 6) }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(T.line).frame(height: 1) }
}

/// A row that lights up a well under the pointer.
struct HoverRow<Content: View>: View {
    var tint: Color? = nil
    @ViewBuilder var content: (Bool) -> Content
    @State private var hover = false
    var body: some View {
        content(hover)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hover ? T.hover : tint ?? .clear))
            .contentShape(Rectangle())
            .onHover { hover = $0 }
    }
}

struct IconButton: View {
    var icon: String
    var help: String
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11.5, weight: .medium))
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hover ? T.hover : .clear))
                .foregroundStyle(hover ? T.ink : T.ink3)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

struct PillButton: View {
    var title: String
    var primary = false
    var action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Text(title).font(sans(12, .medium))
                .padding(.horizontal, 12).frame(height: 26)
                .foregroundStyle(primary ? T.accentInk : T.ink)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(
                    primary ? T.accent.opacity(hover ? 0.26 : 0.18) : hover ? T.selected : T.well))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(primary ? T.accent.opacity(0.32) : T.line))
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hover = $0 }
    }
}

/// Puts an alert's context and the agent prompt on the clipboard.
struct CopyButton: View {
    var text: () -> String
    @State private var copied = false
    @State private var hover = false
    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text(), forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 9.5, weight: .semibold))
                Text(copied ? "Copied" : "Copy for agent").font(sans(11.5))
            }
            .padding(.horizontal, 8).frame(height: 22)
            .foregroundStyle(copied ? T.ok : hover ? T.ink : T.ink2)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(hover ? T.selected : T.well))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(T.line))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct Empty<Action: View>: View {
    var title: String
    var text: String
    @ViewBuilder var action: Action
    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(sans(13, .medium)).foregroundStyle(T.ink)
            Text(text).font(sans(12)).foregroundStyle(T.ink3).multilineTextAlignment(.center)
            action.padding(.top, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ErrorLine: View {
    var text: String
    var body: some View {
        HStack(spacing: 8) {
            Dot(color: T.warn)
            Text(text).font(sans(12)).foregroundStyle(T.ink2).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(T.warn.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(T.warn.opacity(0.18)))
    }
}

// MARK: - Main window

/// Sidebar on the glass, the selected tab as a tile beside it.
struct MainView: View {
    @Bindable var store: AlertStore

    var body: some View {
        HStack(spacing: 8) {
            Sidebar(store: store).frame(width: 196)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(store.tab.rawValue.capitalized).font(sans(14, .semibold)).tracking(-0.15)
                    Text(caption).font(mono(11)).foregroundStyle(T.ink3)
                    Spacer()
                    if store.tab == .settings {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                            Text("Saved").font(sans(12, .medium))
                        }
                        .foregroundStyle(T.ok)
                        .opacity(store.justSaved ? 1 : 0)
                        .animation(.easeOut(duration: 0.15), value: store.justSaved)
                    }
                    IconButton(icon: "arrow.clockwise", help: "Refresh") { Task { await store.refresh() } }
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 8 }
                }
                .padding(.leading, 20).padding(.trailing, 12).frame(height: 48)
                Hairline()
                if let error = store.error {
                    ErrorLine(text: error).padding(.horizontal, 12).padding(.top, 12)
                }
                TabContent(tab: store.tab, store: store)
            }
            .background(T.tileB.opacity(0.62), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(T.edge))
        }
        .padding(8)
        .background {
            T.base.opacity(0.5)
        }
        .ignoresSafeArea()
        .foregroundStyle(T.ink)
        .tint(T.accent)
    }

    private var caption: String {
        switch store.tab {
        case .firing: store.statusLine
        case .history: "last \(store.config.historyHours) hours"
        case .settings: "changes save automatically"
        }
    }
}

struct Sidebar: View {
    @Bindable var store: AlertStore

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear.frame(height: 34)  // traffic lights
            ForEach(Tab.allCases) { tab in
                let on = store.tab == tab
                Button { store.tab = tab } label: {
                    HStack(spacing: 9) {
                        Image(systemName: tab.icon).font(.system(size: 11.5, weight: .medium)).frame(width: 15)
                            .foregroundStyle(on ? T.ink : T.ink3)
                        Text(tab.rawValue.capitalized).font(sans(13, on ? .medium : .regular))
                        Spacer()
                        if let n = store.count(tab) {
                            Text("\(n)").font(mono(11))
                                .foregroundStyle(tab == .firing && store.criticalCount > 0 ? T.bad : T.ink3)
                        }
                    }
                    .padding(.horizontal, 10).frame(height: 30)
                    .foregroundStyle(on ? T.ink : T.ink2)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(0.08))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 4)
    }
}

struct TabContent: View {
    var tab: Tab
    var store: AlertStore
    var body: some View {
        switch tab {
        case .firing: FiringList(store: store)
        case .history: HistoryView(store: store)
        case .settings: SettingsView(store: store)
        }
    }
}

// MARK: - Firing

struct FiringList: View {
    var store: AlertStore

    var body: some View {
        if store.token.isEmpty && !store.devMode {
            Empty(title: "Not connected", text: "Add a Grafana token to see alerts.") {
                PillButton(title: "Open Settings", primary: true) {
                    store.tab = .settings
                    store.openApp()
                }
            }
        } else if !store.loaded {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.firing.isEmpty {
            Empty(title: "No alerts firing", text: "Grafana reports nothing active.") {}
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(["critical", "warning", ""], id: \.self) { sev in
                        let rows = store.firing.filter { sev.isEmpty ? severityRank($0.severity) == 2 : $0.severity == sev }
                        if !rows.isEmpty {
                            VStack(alignment: .leading, spacing: 0) {
                                SectionLabel(title: sev.isEmpty ? "Other" : sev.capitalized, count: rows.count)
                                ForEach(Array(rows.enumerated()), id: \.element.id) { i, alert in
                                    if i > 0 { Hairline().padding(.leading, 24).padding(.trailing, 10) }
                                    FiringRow(alert: alert, store: store)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 12)
            }
            .scrollIndicators(.never)
        }
    }
}

struct SectionLabel: View {
    var title: String
    var count: Int?
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(sans(11.5, .medium)).foregroundStyle(T.ink3)
            if let count { Text("\(count)").font(mono(10.5)).foregroundStyle(T.ink3) }
        }
        .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 4)
    }
}

struct FiringRow: View {
    var alert: FiringAlert
    var store: AlertStore

    var body: some View {
        HoverRow { hover in
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Dot(color: T.severity(alert.severity))
                    Text(alert.name).font(sans(13, .medium)).lineLimit(1)
                    if alert.count > 1 { Text("×\(alert.count)").font(mono(11)).foregroundStyle(T.ink3) }
                    Spacer(minLength: 8)
                    CopyButton { store.agentContext(alert) }
                    Text(duration(Date().timeIntervalSince(alert.since))).font(mono(11.5)).foregroundStyle(T.ink3)
                        .frame(minWidth: 52, alignment: .trailing)
                }
                .frame(height: 22)
                if hasDetail {
                    detail.lineLimit(1).truncationMode(.tail).padding(.leading, 14)
                }
            }
        }
        .onTapGesture { if let url = alert.url { NSWorkspace.shared.open(url) } }
        .help(alert.url == nil ? "" : "Open in Grafana")
    }

    /// Summary, then where it fires, on one line.
    private var detail: Text {
        let summary = Text(alert.summary).font(sans(12)).foregroundStyle(T.ink2)
        let place = Text(alert.whereList.joined(separator: ", ")).font(mono(11)).foregroundStyle(T.ink3)
        switch (alert.summary.isEmpty, alert.whereList.isEmpty) {
        case (false, false): return Text("\(summary)   \(place)")
        case (false, true): return summary
        case (true, false): return place
        case (true, true): return Text("")
        }
    }

    private var hasDetail: Bool { !alert.summary.isEmpty || !alert.whereList.isEmpty }
}

// MARK: - History

struct HistoryView: View {
    var store: AlertStore

    var body: some View {
        if store.history.isEmpty {
            Empty(title: "No history", text: "Nothing fired in the last \(store.config.historyHours) hours.") {}
        } else {
            let now = Date()
            let days = Dictionary(grouping: store.history) { Calendar.current.startOfDay(for: $0.firedAt) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HourStrip(history: store.history, now: now, hours: store.config.historyHours).padding(.horizontal, 20).padding(.vertical, 18)
                    Hairline()
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(days.keys.sorted(by: >), id: \.self) { day in
                            SectionLabel(title: dayTitle(day)).padding(.top, 8)
                            ForEach(days[day]!) { EpisodeRow(episode: $0, now: now, store: store) }
                        }
                    }
                    .padding(10)
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func dayTitle(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

/// How many episodes were firing in each hour of the window.
struct HourStrip: View {
    var history: [Episode]
    var now: Date
    var hours: Int

    var body: some View {
        let start = now.addingTimeInterval(-Double(hours) * 3600)
        let buckets = (0..<hours).map { i in
            let a = start.addingTimeInterval(Double(i) * 3600), b = a.addingTimeInterval(3600)
            let active = history.filter { $0.firedAt < b && ($0.resolvedAt ?? now) > a }
            return (count: active.count, color: T.severity(active.min { severityRank($0.severity) < severityRank($1.severity) }?.severity ?? ""))
        }
        let peak = Double(max(1, buckets.map(\.count).max() ?? 1))
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<hours, id: \.self) { i in
                    let b = buckets[i]
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(b.count == 0 ? AnyShapeStyle(T.ink4) : AnyShapeStyle(b.color))
                        .frame(maxWidth: .infinity)
                        .frame(height: b.count == 0 ? 2 : 4 + 32 * Double(b.count) / peak)
                        .help("\(b.count) firing")
                }
            }
            .frame(height: 36, alignment: .bottom)
            HStack {
                Text("\(hours)h"); Spacer(); Text("\(hours / 2)h"); Spacer(); Text("now")
            }
            .font(mono(10)).foregroundStyle(T.ink3)
        }
    }
}

struct EpisodeRow: View {
    var episode: Episode
    var now: Date
    var store: AlertStore
    @State private var open = false

    var body: some View {
        let firing = episode.resolvedAt == nil
        HoverRow { _ in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(episode.firedAt.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute()))
                        .font(mono(11)).foregroundStyle(T.ink3).frame(width: 36, alignment: .leading)
                    Dot(color: T.severity(episode.severity))
                    Text(episode.name).font(sans(13)).lineLimit(1).layoutPriority(1)
                    Text(episode.whereText).font(mono(11)).foregroundStyle(T.ink3).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(firing ? "firing" : duration((episode.resolvedAt ?? now).timeIntervalSince(episode.firedAt)))
                        .font(mono(11)).foregroundStyle(firing ? T.bad : T.ink2)
                }
                if open {
                    VStack(alignment: .leading, spacing: 4) {
                        detail("fired", episode.firedAt.formatted(date: .abbreviated, time: .standard))
                        detail("resolved", episode.resolvedAt?.formatted(date: .abbreviated, time: .standard) ?? "—")
                        detail("severity", episode.severity.isEmpty ? "—" : episode.severity)
                        if !episode.text.isEmpty {
                            Text(episode.text).font(mono(11)).foregroundStyle(T.ink2).textSelection(.enabled)
                                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(T.well))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(T.line))
                                .padding(.top, 4)
                        }
                        CopyButton { store.agentContext(episode) }.padding(.top, 6)
                    }
                    .padding(.leading, 46)
                }
            }
        }
        .onTapGesture { withAnimation(.snappy(duration: 0.2)) { open.toggle() } }
    }

    private func detail(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(k).font(mono(11)).foregroundStyle(T.ink3).frame(width: 72, alignment: .leading)
            Text(v).font(mono(11)).foregroundStyle(T.ink2)
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Bindable var store: AlertStore
    @State private var url = ""
    @State private var token = ""
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var pending: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                group("Grafana") {
                    row("URL", "Where Cralert reads alerts from.") { input { TextField("https://grafana.example.com", text: $url) } }
                    Hairline()
                    row("Token", "Service account with read access to alerting and annotations. Kept in Keychain.") {
                        input { SecureField("glsa_…", text: $token) }
                    }
                    Hairline()
                    row("Open links at", "Where clicks and Copy for agent send you. Empty: the URL above.") {
                        input { TextField(store.config.grafanaURL, text: $store.config.openURL) }
                    }
                }
                group("Alerts") {
                    row("Check every", "How often Cralert asks Grafana.") {
                        number($store.config.pollSeconds, "s", 5...3600)
                    }
                    Hairline()
                    row("History window", "How far back the History tab goes.") {
                        number($store.config.historyHours, "h", 1...720)
                    }
                    Hairline()
                    row("Hide alerts", "One label per line, as key=value. Matching alerts never show.") {
                        editor($store.config.hiddenLabels, height: 60)
                    }
                    Hairline()
                    row("Where labels", "Labels that say where an alert fires, in order, comma separated.") {
                        input { TextField("", text: $store.config.whereLabels) }
                    }
                }
                group("Popups and sounds") {
                    row("Show popups for", "Then they close by themselves.") {
                        number($store.config.popupSeconds, "s", 2...600)
                    }
                    Hairline()
                    row("Warnings too", "Off: only critical alerts pop up and play a sound.") {
                        toggle($store.config.popupWarnings)
                    }
                    Hairline()
                    row("Sound when an alert fires", "A glass bell, twice.") { toggle($store.config.fireSound) }
                    Hairline()
                    row("Sound when it resolves", "A soft rising chime.") { toggle($store.config.resolveSound) }
                    Hairline()
                    row("Preview", "Show each popup and play its sound.") {
                        HStack(spacing: 6) {
                            PillButton(title: "Critical") { store.onFired([sample]) }
                            PillButton(title: "Resolved") { store.onResolved([sample]) }
                        }
                    }
                }
                group("Agent") {
                    row("Prompt", "Goes first when you copy an alert for an agent. The alert's details follow it.") {
                        editor($store.config.agentPrompt, height: 76)
                    }
                }
                #if DEV
                group("Developer") {
                    row("Developer mode", "Show mock alerts instead of Grafana, to work on the UI.") {
                        toggle(Binding(get: { store.devMode }, set: { store.setDevMode($0) }))
                    }
                    if store.devMode {
                        Hairline()
                        row("Fire", "Adds a firing alert. Critical ones show a popup and play a sound.") {
                            HStack(spacing: 6) {
                                PillButton(title: "Critical") { store.mockFire(severity: "critical") }
                                PillButton(title: "Warning") { store.mockFire(severity: "warning") }
                            }
                        }
                        Hairline()
                        row("Resolve", "Resolves the oldest firing alert, or starts again with fresh mock data.") {
                            HStack(spacing: 6) {
                                PillButton(title: "Oldest") { store.mockResolveOldest() }
                                PillButton(title: "Reset") { store.mockReset() }
                            }
                        }
                    }
                }
                #endif
                group("App") {
                    row("Launch at login", loginError ?? "Start Cralert when you log in.") { toggle($launchAtLogin) }
                    Hairline()
                    row("Quit", "The menu bar icon and popups stop too.") {
                        PillButton(title: "Quit Cralert") { NSApp.terminate(nil) }
                    }
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .onAppear {
            url = store.config.grafanaURL
            token = store.token
        }
        // URL and token save once typing pauses, so each keystroke doesn't hit Keychain and Grafana.
        .onChange(of: [url, token]) {
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, !url.isEmpty, url != store.config.grafanaURL || token != store.token else { return }
                store.save(url: url, token: token)
            }
        }

        // These change what the lists show, so show it now rather than at the next poll.
        .onChange(of: [store.config.hiddenLabels, store.config.whereLabels, store.config.openURL,
                       String(store.config.historyHours)]) { Task { await store.refresh() } }
        .onChange(of: launchAtLogin) { _, on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginError = nil
            } catch {
                loginError = error.localizedDescription
            }
        }
    }

    private func toggle(_ on: Binding<Bool>) -> some View {
        Toggle("", isOn: on).toggleStyle(.switch).controlSize(.mini).labelsHidden()
    }

    private func number(_ value: Binding<Int>, _ unit: String, _ range: ClosedRange<Int>) -> some View {
        HStack(spacing: 6) {
            TextField("", value: Binding(get: { value.wrappedValue },
                                         set: { value.wrappedValue = min(max($0, range.lowerBound), range.upperBound) }),
                      format: .number)
                .textFieldStyle(.plain).font(mono(12)).multilineTextAlignment(.trailing)
                .padding(.horizontal, 8).frame(width: 64, height: 28)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(T.base.opacity(0.7)))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(T.line))
            Text(unit).font(mono(12)).foregroundStyle(T.ink3).frame(width: 12, alignment: .leading)
        }
    }

    private func editor(_ text: Binding<String>, height: CGFloat) -> some View {
        TextEditor(text: text)
            .font(mono(12)).scrollContentBackground(.hidden)
            .padding(.horizontal, 4).padding(.vertical, 6)
            .frame(width: 260, height: height)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(T.base.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(T.line))
    }

    private var sample: FiringAlert {
        FiringAlert(id: "preview", name: "Database disk above 90%", severity: "critical",
                    summary: "db-primary-1 has 6% disk left", whereList: ["prod / db-primary-1"], count: 1,
                    since: Date().addingTimeInterval(-754))
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(sans(11.5, .medium)).foregroundStyle(T.ink3).padding(.leading, 2)
            VStack(alignment: .leading, spacing: 0, content: content)
                .padding(.horizontal, 14)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(T.well))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(T.line))
        }
    }

    private func row<C: View>(_ title: String, _ detail: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(sans(13))
                Text(detail).font(sans(11.5)).foregroundStyle(T.ink3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.vertical, 12)
    }

    private func input<F: View>(@ViewBuilder _ field: () -> F) -> some View {
        field()
            .textFieldStyle(.plain).font(mono(12))
            .padding(.horizontal, 9).frame(width: 260, height: 28)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(T.base.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(T.line))
    }
}

// MARK: - Menu bar panel

/// Quick look from the menu bar; flat floating chrome, as Tern's popovers.
struct RootView: View {
    var store: AlertStore
    var onResize: (CGSize) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Dot(color: store.statusColor)
                Text(store.statusText).font(sans(13, .medium))
                Spacer()
                IconButton(icon: "arrow.clockwise", help: "Refresh") { Task { await store.refresh() } }
                IconButton(icon: "macwindow", help: "Open Cralert") { store.openApp() }
            }
            .padding(.leading, 14).padding(.trailing, 8).frame(height: 42)
            if let error = store.error {
                Hairline()
                ErrorLine(text: error).padding(10)
            } else if store.token.isEmpty && !store.devMode {
                Hairline()
                HStack {
                    Text("Add a Grafana token to see alerts.").font(sans(12)).foregroundStyle(T.ink2)
                    Spacer()
                    PillButton(title: "Open Settings", primary: true) {
                        store.tab = .settings
                        store.openApp()
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            } else if !store.firing.isEmpty {
                Hairline()
                // ponytail: past 6 rows the list scrolls at a fixed height.
                if store.firing.count > 6 {
                    ScrollView { rows }.scrollIndicators(.never).frame(height: 380)
                } else {
                    rows
                }
            }
        }
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            shape.fill(T.panel.opacity(0.72))
        }
        .tint(T.accent)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(T.edge))
        .foregroundStyle(T.ink)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { onResize($0) }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.firing.enumerated()), id: \.element.id) { i, alert in
                if i > 0 { Hairline().padding(.leading, 24).padding(.trailing, 10) }
                FiringRow(alert: alert, store: store)
            }
        }
        .padding(6)
    }
}

// MARK: - Toast

struct ToastView: View {
    var fired: Bool
    var severity = "critical"
    var title: String
    var subtitle: String
    var onTap: () -> Void
    var onClose: () -> Void
    @State private var hover = false

    var body: some View {
        let color = fired ? T.severity(severity) : T.ok
        let label = !fired ? "Resolved" : severity == "critical" ? "Critical alert" : "\(severity.capitalized) alert"
        HStack(alignment: .top, spacing: 10) {
            Dot(color: color).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(label).font(sans(11.5, .medium)).foregroundStyle(color)
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).frame(width: 16, height: 16)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(T.ink3)
                    .opacity(hover ? 1 : 0)
                }
                Text(title).font(sans(13, .medium)).foregroundStyle(T.ink).lineLimit(2)
                if !subtitle.isEmpty {
                    Text(subtitle).font(sans(12)).foregroundStyle(T.ink2).lineLimit(2)
                }
            }
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 11)
        .frame(width: 340, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            shape.fill((!fired ? T.okBg : severity == "critical" ? T.badBg : T.panel).opacity(0.78))
        }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(color.opacity(0.3)))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover { hover = $0 }
        .environment(\.colorScheme, .dark)
    }
}
