import Foundation
import Observation
import Security

struct FiringAlert: Identifiable, Equatable {
    var id: String  // rule uid
    var name: String
    var severity: String
    var summary: String
    var whereList: [String]
    var count: Int
    var since: Date
    var url: URL?
    var labels: [String: String] = [:]  // of its first instance
    var annotations: [String: String] = [:]
}

struct Episode: Identifiable, Equatable {
    var id: String
    var name: String
    var severity: String
    var whereText: String
    var text: String
    var firedAt: Date
    var resolvedAt: Date?  // nil while still firing
    var labels: [String: String] = [:]
}

struct GrafanaAlert: Decodable {
    var labels: [String: String]
    var annotations: [String: String]?
    var startsAt: Date
    var generatorURL: String?
}

struct StateChange: Decodable {
    var alertId: Int64?
    var alertName: String?
    var newState: String?
    var time: Int64
    var text: String?
    var tags: [String]?
}

enum Tab: String, CaseIterable, Identifiable {
    case firing, history, settings
    var id: Self { self }
}

/// Which alerts to hide, and which labels say where an alert fires.
struct LabelRules {
    var hidden: [(key: String, value: String)] = []
    var whereKeys = ["environment", "instance", "subname", "slot_name"]

    func isHidden(_ labels: [String: String]) -> Bool { hidden.contains { labels[$0.key] == $0.value } }
    func place(_ labels: [String: String]) -> String {
        whereKeys.compactMap { labels[$0] }.filter { !$0.isEmpty }.joined(separator: " / ")
    }
}

func severityRank(_ s: String) -> Int { ["critical": 0, "warning": 1][s] ?? 2 }

private func firstNonEmpty(_ xs: String?...) -> String { xs.compactMap { $0 }.first { !$0.isEmpty } ?? "" }

/// Groups alert instances by rule, most severe and then oldest first.
func groupFiring(_ alerts: [GrafanaAlert], rules: LabelRules = LabelRules()) -> [FiringAlert] {
    var byKey: [String: FiringAlert] = [:]
    var order: [String] = []
    for a in alerts where !rules.isHidden(a.labels) {
        let key = firstNonEmpty(a.labels["__alert_rule_uid__"], a.labels["alertname"])
        var g = byKey[key] ?? {
            order.append(key)
            return FiringAlert(
                id: key, name: firstNonEmpty(a.labels["alertname"], "?"), severity: a.labels["severity"] ?? "",
                summary: (a.annotations?["summary"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                whereList: [], count: 0, since: a.startsAt,
                url: a.generatorURL.flatMap(URL.init(string:)),
                labels: a.labels, annotations: a.annotations ?? [:])
        }()
        g.count += 1
        g.since = min(g.since, a.startsAt)
        if let s = a.labels["severity"], severityRank(s) < severityRank(g.severity) { g.severity = s }
        let w = rules.place(a.labels)
        if !w.isEmpty && !g.whereList.contains(w) { g.whereList.append(w) }
        byKey[key] = g
    }
    return order.map { var g = byKey[$0]!; g.whereList.sort(); return g }
        .sorted { (severityRank($0.severity), $0.since) < (severityRank($1.severity), $1.since) }
}

/// Pairs each series' move into Alerting with its next return to a non-firing
/// state, newest first. Recovering still counts as firing.
func episodes(_ changes: [StateChange], rules: LabelRules = LabelRules()) -> [Episode] {
    var open: [String: Int] = [:]
    var out: [Episode] = []
    for c in changes.sorted(by: { $0.time < $1.time }) {
        let key = "\(c.alertId ?? 0)|\((c.tags ?? []).joined(separator: ","))"
        let at = Date(timeIntervalSince1970: Double(c.time) / 1000)
        let state = c.newState ?? ""
        let firing = state.hasPrefix("Alerting") || state.hasPrefix("Recovering")
        switch (firing, open[key]) {
        case (true, nil):
            var labels: [String: String] = [:]
            for tag in c.tags ?? [] {
                if let i = tag.firstIndex(of: ":") { labels[String(tag[..<i])] = String(tag[tag.index(after: i)...]) }
            }
            if rules.isHidden(labels) { continue }
            open[key] = out.count
            out.append(Episode(id: "\(key)|\(c.time)", name: c.alertName ?? "?", severity: labels["severity"] ?? "",
                               whereText: rules.place(labels), text: c.text ?? "", firedAt: at, labels: labels))
        case (false, let i?):
            out[i].resolvedAt = at
            open[key] = nil
        default: break
        }
    }
    return out.reversed()
}

/// Moves a Grafana link onto the "open links at" URL, when one is set.
func moveLink(_ url: URL?, to openURL: String) -> URL? {
    guard let url, let open = URL(string: openURL.trimmingCharacters(in: .whitespaces)), open.host != nil,
          var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
    c.scheme = open.scheme
    c.host = open.host
    c.port = open.port
    let prefix = open.path.hasSuffix("/") ? String(open.path.dropLast()) : open.path
    c.path = prefix + c.path
    return c.url ?? url
}

/// Every setting, saved as one JSON value in UserDefaults.
struct Config: Codable, Equatable {
    var grafanaURL = ""
    var openURL = ""  // empty: links open on grafanaURL
    var pollSeconds = 15
    var historyHours = 48
    var popupSeconds = 10
    var popupWarnings = false
    var fireSound = true
    var resolveSound = true
    var hiddenLabels = ""
    var whereLabels = "environment, instance, subname, slot_name"
    var agentPrompt = "Look into what's causing this and how to fix it please."

    var rules: LabelRules {
        LabelRules(
            hidden: hiddenLabels.split(whereSeparator: \.isNewline).compactMap { line in
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                return parts.count == 2 && !parts[0].isEmpty ? (parts[0], parts[1]) : nil
            },
            whereKeys: whereLabels.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    static func load() -> Config {
        if let d = UserDefaults.standard.data(forKey: "config"), let c = try? JSONDecoder().decode(Config.self, from: d) {
            return c
        }
        var c = Config()
        if let url = UserDefaults.standard.string(forKey: "grafanaURL") { c.grafanaURL = url }  // before Config existed
        return c
    }

    static var persist = true  // off while rendering README screenshots

    func save() {
        guard Config.persist else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "config")
    }
}

extension Config {
    /// Keys missing from an older save take their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? def }
        self.init(grafanaURL: v(.grafanaURL, d.grafanaURL), openURL: v(.openURL, d.openURL),
                  pollSeconds: v(.pollSeconds, d.pollSeconds), historyHours: v(.historyHours, d.historyHours),
                  popupSeconds: v(.popupSeconds, d.popupSeconds), popupWarnings: v(.popupWarnings, d.popupWarnings),
                  fireSound: v(.fireSound, d.fireSound), resolveSound: v(.resolveSound, d.resolveSound),
                  hiddenLabels: v(.hiddenLabels, d.hiddenLabels), whereLabels: v(.whereLabels, d.whereLabels),
                  agentPrompt: v(.agentPrompt, d.agentPrompt))
    }
}

struct GrafanaError: LocalizedError { var errorDescription: String? }

enum Grafana {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        let f = ISO8601DateFormatter()
        // Grafana sends nanosecond fractions that ISO8601DateFormatter rejects.
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            guard let date = f.date(from: String(s.prefix(19)) + "Z") else {
                throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "bad date \(s)"))
            }
            return date
        }
        return d
    }()

    static func get<T: Decodable>(_ base: URL, _ path: String, _ query: [String: String], token: String) async throws -> T {
        var comps = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        var req = URLRequest(url: comps.url!, timeoutInterval: 10)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw GrafanaError(errorDescription: [401, 403].contains(code)
                ? "Grafana rejected the token (HTTP \(code))" : "Grafana \(path): HTTP \(code)")
        }
        return try decoder.decode(T.self, from: data)
    }
}

enum Keychain {
    static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                       kSecAttrService as String: "dev.cralert.app",
                                       kSecAttrAccount as String: "grafana-token"]
    static func get() -> String {
        var q = query
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(decoding: d, as: UTF8.self)
    }
    static func set(_ value: String) {
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var q = query
        q[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
}

@MainActor @Observable final class AlertStore {
    var firing: [FiringAlert] = []
    var history: [Episode] = []
    var error: String?
    var updatedAt: Date?
    var loading = false
    var tab: Tab = .firing
    var config = Config.load() { didSet { if config != oldValue { config.save(); flashSaved() } } }
    var justSaved = false  // for the "Saved" mark
    var loaded = false  // true after the first good poll
    @ObservationIgnored private var savedTask: Task<Void, Never>?
    @ObservationIgnored private var historyAt = Date.distantPast
    var token = Keychain.get()

    @ObservationIgnored var onFired: ([FiringAlert]) -> Void = { _ in }
    @ObservationIgnored var onResolved: ([FiringAlert]) -> Void = { _ in }
    @ObservationIgnored var onUpdate: () -> Void = {}
    @ObservationIgnored var openApp: () -> Void = {}
    // Nil until the first good poll, so launching the app is silent.
    @ObservationIgnored private var lastNotable: [String: FiringAlert]?

    var criticalCount: Int { firing.filter { $0.severity == "critical" }.count }

    func save(url: String, token: String) {
        config.grafanaURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.set(self.token)
        flashSaved()
        lastNotable = nil
        Task { await refresh() }
    }

    func openLink(_ url: URL?) -> URL? { moveLink(url, to: config.openURL) }

    /// What "Copy for agent" puts on the clipboard: the prompt, then everything known about the alert.
    func agentContext(_ a: FiringAlert) -> String {
        var lines = [config.agentPrompt, "", "Grafana alert: \(a.name)",
                     "Severity: \(a.severity.isEmpty ? "none" : a.severity)",
                     "State: firing for \(duration(Date().timeIntervalSince(a.since))), since \(a.since.ISO8601Format())"]
        if a.count > 1 { lines.append("Instances firing: \(a.count)") }
        if !a.whereList.isEmpty { lines.append("Where: \(a.whereList.joined(separator: ", "))") }
        for (k, v) in a.annotations.sorted(by: { $0.key < $1.key }) where !v.isEmpty { lines.append("\(k): \(v)") }
        if let url = openLink(a.url) { lines.append("Grafana: \(url.absoluteString)") }
        lines.append("Labels:")
        lines += a.labels.sorted { $0.key < $1.key }.map { "  \($0.key)=\($0.value)" }
        return lines.joined(separator: "\n")
    }

    func agentContext(_ e: Episode) -> String {
        var lines = [config.agentPrompt, "", "Grafana alert: \(e.name)",
                     "Severity: \(e.severity.isEmpty ? "none" : e.severity)",
                     "Fired: \(e.firedAt.ISO8601Format())",
                     e.resolvedAt.map { "Resolved: \($0.ISO8601Format()), after \(duration($0.timeIntervalSince(e.firedAt)))" }
                         ?? "Resolved: no, still firing"]
        if !e.whereText.isEmpty { lines.append("Where: \(e.whereText)") }
        if !e.text.isEmpty { lines.append("Details: \(e.text)") }
        lines.append("Labels:")
        lines += e.labels.sorted { $0.key < $1.key }.map { "  \($0.key)=\($0.value)" }
        return lines.joined(separator: "\n")
    }

    private func flashSaved() {
        justSaved = true
        savedTask?.cancel()
        savedTask = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { justSaved = false }
        }
    }

    func start() {
        Task {
            while true {
                await refresh(full: false)
                try? await Task.sleep(for: .seconds(max(5, config.pollSeconds)))
            }
        }
    }

    /// `full: false` skips the history query when it ran in the last minute; the timed poll
    /// only needs current alerts to catch fires and resolves.
    func refresh(full: Bool = true) async {
        #if DEV
        if devMode {
            apply(alerts: mockAlerts, changes: mockChanges, at: Date())
            onUpdate()
            return
        }
        #endif
        guard !loading, !token.isEmpty else { return }
        guard let base = URL(string: config.grafanaURL), base.scheme != nil else { error = "Bad Grafana URL"; return }
        loading = true
        defer { loading = false; onUpdate() }
        let now = Date()
        let token = token
        let needHistory = full || now.timeIntervalSince(historyAt) >= 60
        let hours = config.historyHours
        @Sendable func fetchChanges() async throws -> [StateChange]? {
            guard needHistory else { return nil }
            return try await Grafana.get(base, "/api/annotations", [
                "type": "alert", "limit": "10000",
                "from": String(Int64(now.addingTimeInterval(-Double(hours) * 3600).timeIntervalSince1970 * 1000)),
                "to": String(Int64(now.timeIntervalSince1970 * 1000)),
            ], token: token)
        }
        do {
            async let alerts: [GrafanaAlert] = Grafana.get(
                base, "/api/alertmanager/grafana/api/v2/alerts",
                ["active": "true", "silenced": "false", "inhibited": "false"], token: token)
            // ponytail: ~2k state changes per 48h today; past 10k the oldest drop off.
            async let changes = fetchChanges()
            let (a, c) = try await (alerts, changes)
            if c != nil { historyAt = now }
            if !devMode { apply(alerts: a, changes: c, at: now) }
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// Shows a poll's data and fires popups for what changed since the last one.
    private func apply(alerts: [GrafanaAlert], changes: [StateChange]?, at now: Date) {
        let rules = config.rules
        // Assign only on change: each set re-renders every view that reads it.
        let f = groupFiring(alerts, rules: rules).map { var a = $0; a.url = openLink(a.url); return a }
        if f != firing { firing = f }
        if let changes {
            let h = episodes(changes, rules: rules)
            if h != history { history = h }
        }
        if error != nil { error = nil }
        if !loaded { loaded = true }
        updatedAt = now
        // Critical alerts pop up; warnings too when the setting says so.
        let levels: Set<String> = config.popupWarnings ? ["critical", "warning"] : ["critical"]
        let notable = Dictionary(uniqueKeysWithValues: firing.filter { levels.contains($0.severity) }.map { ($0.id, $0) })
        if let last = lastNotable {
            let ids = Set(firing.map(\.id))
            let fired = notable.values.filter { last[$0.id] == nil }.sorted { $0.since < $1.since }
            let resolved = last.values.filter { !ids.contains($0.id) }
            if !fired.isEmpty { onFired(fired) }
            if !resolved.isEmpty { onResolved(resolved) }
        }
        lastNotable = notable
    }

    // MARK: Developer mode: mock data in place of Grafana, through the same code path.
    // Only in DEV builds (`./build.sh`); release builds (`./build.sh release`) leave it out.

    #if !DEV
    var devMode: Bool { false }
    #else

    var devMode = UserDefaults.standard.bool(forKey: "devMode")
    @ObservationIgnored private var mockAlerts: [GrafanaAlert] = []
    @ObservationIgnored private var mockChanges: [StateChange] = []
    @ObservationIgnored private var mockSeries: [String: StateChange] = [:]  // alert uid -> its Alerting change
    @ObservationIgnored private var mockCount = 0

    func setDevMode(_ on: Bool) {
        devMode = on
        UserDefaults.standard.set(on, forKey: "devMode")
        firing = []
        history = []
        updatedAt = nil
        if on { mockReset() } else { lastNotable = nil; Task { await refresh() } }
    }

    /// A believable starting point, loaded silently: a few alerts firing, 48h of history.
    func mockReset() {
        mockAlerts = []
        mockChanges = []
        mockSeries = [:]
        let now = Date()
        for _ in 0..<26 {
            let rule = Mock.rules.randomElement()!
            let fired = now.addingTimeInterval(-Double.random(in: 1800...(Double(config.historyHours) * 3600)))
            let alerting = mockChange(rule, state: "Alerting", at: fired)
            mockChanges += [alerting, Self.normal(alerting, at: min(now, fired.addingTimeInterval(Double.random(in: 120...9000))))]
        }
        for (i, ago) in [(0, 2.6), (2, 7.5), (3, 0.4), (5, 26.0)] { mockFire(Mock.rules[i], at: now.addingTimeInterval(-ago * 3600)) }
        lastNotable = nil
        Task { await refresh() }
    }

    func mockFire(severity: String) {
        let rules = Mock.rules.filter { $0.severity == severity }
        mockFire(rules[mockCount % rules.count], at: Date())
        Task { await refresh() }
    }

    func mockResolveOldest() {
        guard let i = mockAlerts.indices.min(by: { mockAlerts[$0].startsAt < mockAlerts[$1].startsAt }) else { return }
        let uid = mockAlerts.remove(at: i).labels["__alert_rule_uid__"]!
        if let alerting = mockSeries.removeValue(forKey: uid) { mockChanges.append(Self.normal(alerting, at: Date())) }
        Task { await refresh() }
    }

    private func mockFire(_ rule: Mock.Rule, at: Date) {
        mockCount += 1
        let uid = "mock-\(mockCount)"
        var labels = rule.labels
        labels["__alert_rule_uid__"] = uid
        labels["alertname"] = rule.name
        labels["severity"] = rule.severity
        mockAlerts.append(GrafanaAlert(labels: labels, annotations: ["summary": rule.summary, "runbook_url": rule.runbook],
                                       startsAt: at, generatorURL: config.grafanaURL + "/alerting/list"))
        let alerting = mockChange(rule, state: "Alerting", at: at)
        mockSeries[uid] = alerting
        mockChanges.append(alerting)
    }

    private func mockChange(_ rule: Mock.Rule, state: String, at: Date) -> StateChange {
        mockCount += 1
        let tags = (rule.labels.merging(["alertname": rule.name, "severity": rule.severity]) { a, _ in a })
            .map { "\($0.key):\($0.value)" }.sorted()
        return StateChange(alertId: Int64(mockCount), alertName: rule.name, newState: state,
                           time: Int64(at.timeIntervalSince1970 * 1000), text: rule.summary, tags: tags)
    }

    private static func normal(_ c: StateChange, at: Date) -> StateChange {
        var n = c
        n.newState = "Normal"
        n.time = Int64(at.timeIntervalSince1970 * 1000)
        return n
    }
    #endif
}

#if DEV
enum Mock {
    struct Rule {
        var name, severity, summary: String
        var labels: [String: String]
        var runbook = ""
    }

    static let rules: [Rule] = [
        Rule(name: "Database disk above 90%", severity: "critical", summary: "db-primary-1 has 6% disk left",
             labels: ["environment": "prod", "instance": "db-primary-1"], runbook: "https://example.com/runbooks/db-disk"),
        Rule(name: "API p99 latency above 1s", severity: "critical", summary: "p99 is 1.8s on /api/orders",
             labels: ["environment": "prod", "instance": "api-2"]),
        Rule(name: "Worker memory above 85%", severity: "warning", summary: "worker-0 is at 88% RAM",
             labels: ["environment": "prod", "instance": "worker-0"]),
        Rule(name: "Replication slot lag", severity: "warning", summary: "Slot lag is 2.1 GB and rising",
             labels: ["environment": "prod", "slot_name": "reporting_slot"]),
        Rule(name: "Redis evictions", severity: "critical", summary: "12k keys evicted in 5m",
             labels: ["environment": "prod", "instance": "redis-cache-2"]),
        Rule(name: "Queue consumer stalled", severity: "info", summary: "No jobs processed for 20m",
             labels: ["environment": "prod", "subname": "emails"]),
        Rule(name: "Cron job failed: nightly_backup", severity: "warning", summary: "",
             labels: ["environment": "staging", "instance": "cron-1"]),
        Rule(name: "Search fallback active", severity: "warning", summary: "4% of queries fell back to keyword search",
             labels: ["environment": "prod", "instance": "search-1"]),
    ]
}

#endif

/// `CrAlert --selftest`: grouping, episodes, parsing and settings.
func selfTest() {
    let disk = ["alertname:Disk", "instance:a", "severity:critical"]
    let other = ["alertname:Disk", "instance:b", "severity:critical"]
    func c(_ id: Int64, _ name: String, _ state: String, _ t: Int64, _ tags: [String]?) -> StateChange {
        StateChange(alertId: id, alertName: name, newState: state, time: t, text: "", tags: tags)
    }
    let hide = Config(hiddenLabels: "component=bot\nwatchdog=heartbeat").rules
    let eps = episodes([
        c(1, "Disk", "Normal", 5000, disk), c(1, "Disk", "Alerting", 4000, disk),
        c(1, "Disk", "Alerting", 3500, other), c(1, "Disk", "Recovering", 3000, disk),
        c(1, "Disk", "Alerting", 2000, disk), c(1, "Disk", "Pending", 1000, disk),
        c(2, "Old", "Normal", 500, nil),
        c(3, "Bot", "Normal", 4500, ["component:bot"]), c(3, "Bot", "Alerting", 4200, ["component:bot"]),
        c(4, "Watchdog", "Alerting", 4100, ["watchdog:heartbeat"]),
    ], rules: hide)
    precondition(eps.count == 2, "episodes: \(eps)")
    precondition(eps[0].whereText == "b" && eps[0].resolvedAt == nil && eps[0].firedAt.timeIntervalSince1970 == 3.5)
    precondition(eps[1].whereText == "a" && eps[1].severity == "critical" && eps[1].firedAt.timeIntervalSince1970 == 2
                 && eps[1].resolvedAt?.timeIntervalSince1970 == 5)

    let t0 = Date(timeIntervalSince1970: 0)
    func a(_ labels: [String: String], _ at: Date) -> GrafanaAlert { GrafanaAlert(labels: labels, startsAt: at) }
    let g = groupFiring([
        a(["__alert_rule_uid__": "w", "alertname": "Warn", "severity": "warning"], t0),
        a(["__alert_rule_uid__": "c", "alertname": "Crit", "severity": "warning", "instance": "b"], t0 + 3600),
        a(["__alert_rule_uid__": "c", "alertname": "Crit", "severity": "critical", "instance": "a"], t0 + 7200),
        a(["__alert_rule_uid__": "lm", "alertname": "Bot", "severity": "critical", "component": "bot"], t0),
        a(["__alert_rule_uid__": "wd", "alertname": "Watchdog", "watchdog": "heartbeat"], t0),
    ], rules: hide)
    precondition(g.count == 2 && g[0].id == "c" && g[0].severity == "critical" && g[0].count == 2
                 && g[0].since == t0 + 3600 && g[0].whereList == ["a", "b"], "grouped: \(g)")

    let json = #"[{"labels":{"alertname":"X"},"startsAt":"2026-11-27T05:00:40.123456789Z"}]"#
    let parsed = try! Grafana.decoder.decode([GrafanaAlert].self, from: Data(json.utf8))
    precondition(parsed[0].startsAt == ISO8601DateFormatter().date(from: "2026-11-27T05:00:40Z"))
    let old = try! JSONDecoder().decode(Config.self, from: Data(#"{"pollSeconds":30}"#.utf8))
    precondition(old.pollSeconds == 30 && old.historyHours == 48 && old.agentPrompt == Config().agentPrompt)
    let rules = Config(hiddenLabels: "a=b\n junk \nc = d").rules
    precondition(rules.hidden.map(\.key) == ["a", "c"] && rules.isHidden(["c": "d"]) && !rules.isHidden(["a": "x"]))
    let link = URL(string: "http://10.0.0.5:3000/alerting/grafana/abc/view?orgId=1")
    precondition(moveLink(link, to: "")?.absoluteString == link?.absoluteString)
    precondition(moveLink(link, to: "https://grafana.example.com")?.absoluteString
                 == "https://grafana.example.com/alerting/grafana/abc/view?orgId=1")
    print("selftest ok")
}
