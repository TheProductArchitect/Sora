// Security alerts from netwatch (~/netwatch), shown in the menu.
// Wilma only reads its file. It never runs netwatch, which would then borrow Wilma's screen and keyboard permissions.
import AppKit
import SwiftUI

struct Netwatch: Decodable {
    struct Alert: Decodable {
        let id: Int, severity: String, title: String, detail: String, advice: String, explanation: String?
        let raised: Double, last: Double
        var key: String { "\(id):\(raised)" }
    }
    struct Overview: Decodable {
        let learning_days_left: Double, devices: Int, online: Int, accepting: Int, startup: Int, scans_today: Int, report: String?
    }
    let scanned: Double, errors: String, alerts: [Alert], overview: Overview?

    enum State { case missing, unreadable, ok(Netwatch) }
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("netwatch")
    static let file = folder.appendingPathComponent("data/alerts.json")

    static func load(_ url: URL = file) -> State {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url), let feed = try? JSONDecoder().decode(Netwatch.self, from: data) else { return .unreadable }
        return .ok(feed)
    }

    /// Alerts you have already had open in the menu.
    static var seen: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "netwatchSeen") ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: "netwatchSeen") }
    }
    var unseen: [Alert] { let seen = Self.seen; return alerts.filter { !seen.contains($0.key) } }
    func markSeen() { Self.seen = Set(alerts.map(\.key)) }

    /// Scans run about once a minute, so a long gap means netwatch has stopped, not that all is well.
    func isStale(_ now: Date = Date()) -> Bool { now.timeIntervalSince1970 - scanned > 600 }

    /// The one line in Wilma's menu. Everything else is in its submenu. Nil when netwatch isn't installed.
    @MainActor static func entry(_ state: State, target: AnyObject & NSMenuDelegate, copy: Selector, open: Selector) -> NSMenuItem? {
        var status = "can't read alerts"
        switch state {
        case .missing: return nil
        case .unreadable: break
        case .ok(let feed):
            let count = feed.alerts.count, new = feed.unseen.count
            status = feed.isStale() ? "stopped checking" : new > 0 ? "\(new) new alert\(new == 1 ? "" : "s")"
                : count > 0 ? "\(count) alert\(count == 1 ? "" : "s")" : feed.errors.isEmpty ? "no alerts" : "some checks failed"
        }
        let entry = NSMenuItem(title: "Netwatch \u{00B7} " + status, action: nil, keyEquivalent: ""), menu = NSMenu()
        menu.items = items(state, target: target, copy: copy, open: open)
        menu.delegate = target; entry.submenu = menu
        return entry
    }

    @MainActor static func items(_ state: State, target: AnyObject, copy: Selector, open: Selector, now: Date = Date()) -> [NSMenuItem] {
        func line(_ text: String, _ symbol: String) -> NSMenuItem {
            let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil); return item
        }
        guard case .ok(let feed) = state else {
            if case .missing = state { return [] }
            return [line("Can't read netwatch's alerts", "questionmark.circle")]
        }
        let date = Date(timeIntervalSince1970: feed.scanned)
        let time = date.formatted(date: Calendar.current.isDate(date, inSameDayAs: now) ? .omitted : .abbreviated, time: .shortened)
        var items: [NSMenuItem] = [.sectionHeader(title: "Checked \(time)")]
        if feed.isStale(now) { items.append(line("netwatch has stopped checking", "exclamationmark.triangle")) }
        if !feed.errors.isEmpty {
            let failed = line("Some checks failed", "exclamationmark.triangle"); failed.toolTip = feed.errors; items.append(failed)
        }
        if feed.alerts.isEmpty && items.count == 1 { items.append(line("No alerts", "checkmark.shield")) }
        let unseen = Set(feed.unseen.map(\.key))
        for alert in feed.alerts.prefix(6) {
            let title = alert.title.count > 48 ? alert.title.prefix(47) + "\u{2026}" : alert.title
            let item = line((unseen.contains(alert.key) ? "\u{25CF} " : "") + title, alert.severity == "high" ? "exclamationmark.shield.fill" : "exclamationmark.shield")
            item.toolTip = alert.title
            let detail = NSMenuItem(), view = NSHostingView(rootView: AlertDetail(alert: alert))
            view.frame.size = view.fittingSize; detail.view = view
            let stop = NSMenuItem(title: "Copy Command to Stop Reporting This", action: copy, keyEquivalent: "")
            stop.target = target; stop.representedObject = "~/netwatch/netwatch.py trust \(alert.id)"
            stop.toolTip = "Paste it into Terminal if you know this alert is harmless."
            let menu = NSMenu(); menu.items = [detail, .separator(), stop]
            item.submenu = menu; items.append(item)
        }
        if feed.alerts.count > 6 { items.append(line("\(feed.alerts.count - 6) more: run netwatch.py alerts", "ellipsis")) }
        if let o = feed.overview {
            let left = Int(o.learning_days_left.rounded(.up))
            let item = line(left > 0 ? "Learning what's normal \u{00B7} \(left) day\(left == 1 ? "" : "s") left" : "Watching for anything new", "eye")
            let menu = NSMenu()
            menu.items = [.sectionHeader(title: "Seen so far"),
                          line("Devices on your network: \(o.devices)", "wifi"),
                          line("Programs using the network: \(o.online)", "arrow.up.arrow.down"),
                          line("Programs accepting connections: \(o.accepting)", "antenna.radiowaves.left.and.right"),
                          line("Startup and login files: \(o.startup)", "power"),
                          line("Scans in the last 24 hours: \(o.scans_today)", "clock")]
            // Only a plain file name inside the reports folder is ever opened.
            if let name = o.report, name.hasSuffix(".md"), !name.contains("/") {
                let report = NSMenuItem(title: "Open Latest Report", action: open, keyEquivalent: "")
                report.target = target; report.representedObject = folder.appendingPathComponent("data/reports/" + name)
                menu.addItem(.separator()); menu.addItem(report)
            }
            item.submenu = menu; items.append(.separator()); items.append(item)
        }
        return items
    }
}

struct AlertDetail: View {
    let alert: Netwatch.Alert
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(alert.title).font(.system(size: 13, weight: .semibold))
            Text("\(alert.severity) \u{00B7} last seen \(Date(timeIntervalSince1970: alert.last).formatted(date: .abbreviated, time: .shortened))")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Text(alert.detail).font(.system(size: 11, design: .monospaced))
            Text(alert.advice).font(.system(size: 12))
            if let text = alert.explanation, !text.isEmpty {
                Text("Local model, may be wrong: " + text).font(.system(size: 11).italic()).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14).padding(.vertical, 8).frame(width: 340, alignment: .leading)
    }
}
