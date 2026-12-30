import Charts
import SwiftUI

struct HistoryView: View {
    @State private var records: [Record] = []
    @State private var search = ""
    @State private var days = 30
    @State private var confirmDelete = false
    @State private var tab = "dictation"
    @ObservedObject private var clip = Clip.shared
    @State private var open: Set<UUID> = []

    // Dictation and the assistant are kept apart.
    private var recent: [Record] { records.filter { ($0.kind == "dictation") == (tab == "dictation") && (days == 0 || $0.date > Date().addingTimeInterval(-Double(days) * 86400)) } }
    private var shown: [Record] {
        search.isEmpty ? recent : recent.filter { ($0.request + " " + $0.result + " " + $0.app + " " + $0.tools.joined(separator: " ")).localizedCaseInsensitiveContains(search) }
    }
    private func place(_ r: Record) -> String { r.model.hasPrefix("claude") ? "Claude" : "On this Mac" }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("history").font(.system(size: 22, weight: .heavy)).tracking(-0.5)
                Spacer()
                Picker("", selection: $days) { Text("7 days").tag(7); Text("30 days").tag(30); Text("All").tag(0) }.pickerStyle(.segmented).frame(width: 220)
            }
            Picker("", selection: $tab) { Text("Dictation").tag("dictation"); Text("Assistant").tag("assistant") }.pickerStyle(.segmented).labelsHidden()
            if tab == "assistant" {
                HStack(spacing: 28) {
                    number("requests", "\(recent.count)")
                    number("web searches", "\(recent.filter { $0.kind == "search" }.count)")
                    number("sent to claude", "\(recent.filter { place($0) == "Claude" }.count)")
                    number("average wait", wait)
                }
                Chart(recent) { r in
                    BarMark(x: .value("Day", r.date, unit: .day), y: .value("Requests", 1)).foregroundStyle(by: .value("Where", place(r)))
                }
                .frame(height: 140)
            }
            TextField("Search history", text: $search).textFieldStyle(.roundedBorder)
            List(shown) { r in row(r) }.listStyle(.inset)
            HStack {
                Text(History.chosen == nil && !Pref.text("historyFolder").isEmpty ? "The drive isn't connected. New entries are kept on this Mac for now." : "Encrypted. Secrets are removed before saving.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if clip.showing { Label("Copied", systemImage: "checkmark").font(.system(size: 11)).foregroundStyle(.green) }
                Button("Delete All…", role: .destructive) { confirmDelete = true }
            }
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 620)
        .onAppear { records = History.all() }
        .confirmationDialog("Delete all history? This can't be undone.", isPresented: $confirmDelete) {
            Button("Delete All", role: .destructive) { History.deleteAll(); records = History.all() }
        }
    }

    private var wait: String {
        let timed = recent.filter { $0.seconds > 0 }
        return timed.isEmpty ? "–" : String(format: "%.1fs", timed.map(\.seconds).reduce(0, +) / Double(timed.count))
    }
    private func number(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) { Eyebrow(text: label, color: .secondary); Text(value).font(.system(size: 26, weight: .light)).monospacedDigit() }
    }
    /// Clicking an entry copies it, and highlighting copies that part. Assistant entries have an arrow for what was used.
    private func row(_ r: Record) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 3) {
                    if r.kind != "dictation" { Text(r.request).font(.system(size: 13, weight: .semibold)).lineLimit(2).copies(r.request) }
                    Text(r.result).font(.system(size: 13)).lineLimit(open.contains(r.id) ? nil : 3).copies(r.result)
                    Text(r.date.formatted(date: .abbreviated, time: .shortened) + (r.kind == "dictation" ? "" : " \u{00B7} " + (r.model.isEmpty ? "on this mac" : r.model)))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if open.contains(r.id) {
                    ForEach(Array(r.tools.enumerated()), id: \.offset) { Text($0.element).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled) }
                }
            }
            if r.kind != "dictation" {
                Button("Details", systemImage: open.contains(r.id) ? "chevron.down" : "chevron.right") {
                    if open.remove(r.id) == nil { open.insert(r.id) }
                }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
