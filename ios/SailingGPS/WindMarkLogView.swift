import SwiftUI
import CoreLocation
import UIKit

private struct WindMarkPoint: Codable {
    var date: String
    var time: String
    var mark_tag: String
    var latitude: Double
    var longitude: Double
}

private struct LegacyWindMarkPoint: Decodable {
    var time: String
    var mark_a_latitude: Double
    var mark_a_longitude: Double
    var mark_b_latitude: Double
    var mark_b_longitude: Double
}

private struct WindObservation: Codable {
    var time: String
    var latitude: Double
    var longitude: Double
    var wind_from_deg: Double
    var wind_speed_kn: Double
}

/// Wind readings are entered by the sailor; GPS supplies the observation position.
/// Each mark tag and the current GPS fix are stored as one row.
struct WindMarkLogView: View {
    @ObservedObject var gps: GPSRecorder
    var onClose: () -> Void

    @State private var selectedLog = 0
    @State private var markTag = ""
    @State private var windDirection = ""
    @State private var windSpeed = ""
    @State private var markRows: [WindMarkPoint] = []
    @State private var windRows: [WindObservation] = []
    @State private var notice = ""
    @State private var history: LogKind?
    @State private var pendingDeletion: Int?

    private enum LogKind: String, Identifiable {
        case mark, wind
        var id: String { rawValue }
        var title: String { self == .mark ? "マークの記録一覧" : "風の記録一覧" }
    }
    @FocusState private var editing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Picker("記録", selection: $selectedLog) {
                    Text("マーク").tag(0)
                    Text("風").tag(1)
                }.pickerStyle(.segmented)

                if selectedLog == 0 {
                    Section("マーク位置") {
                        Text("現在地: " + coordinateText(freshLocation?.coordinate))
                            .font(.footnote).foregroundColor(freshLocation == nil ? Color.orange : Color.secondary)
                        TextField("マーク名（例: 1, 2S, 2P）", text: $markTag)
                            .textInputAutocapitalization(.characters).accessibilityIdentifier("mark-tag")
                            .focused($editing)
                        Button("現在地のマークを記録", systemImage: "mappin.and.ellipse") { saveMark() }
                            .disabled(freshLocation == nil || markTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("record-mark")
                    }
                    Section("記録済み: \(markRows.count)件") {
                        Button("記録一覧") { history = .mark }
                            .accessibilityIdentifier("mark-history")
                        ShareLinkButton(title: "マークCSVを共有", identifier: "share-marks", export: exportMarks)
                    }
                } else {
                    Section("風の記録") {
                        Text("記録位置: " + coordinateText(freshLocation?.coordinate))
                            .font(.footnote).foregroundStyle(freshLocation == nil ? .orange : .secondary)
                        HStack {
                            Text("風向（風上の方位）")
                            Spacer()
                            TextField("0–359", text: $windDirection).keyboardType(.decimalPad).accessibilityIdentifier("wind-direction")
                                .multilineTextAlignment(.trailing).frame(width: 100)
                            Text("°")
                        }
                        HStack {
                            Text("風速")
                            Spacer()
                            TextField("例 8.5", text: $windSpeed).keyboardType(.decimalPad).accessibilityIdentifier("wind-speed")
                                .multilineTextAlignment(.trailing).frame(width: 100)
                            Text("kn")
                        }
                        Button("現在地で風を記録", systemImage: "wind") { saveWind() }
                            .disabled(freshLocation == nil).accessibilityIdentifier("record-wind")
                    }
                    Section("記録済み: \(windRows.count)件") {
                        Button("記録一覧") { history = .wind }
                            .accessibilityIdentifier("wind-history")
                        ShareLinkButton(title: "風CSVを共有", identifier: "share-wind", export: exportWind)
                    }
                }
                if !notice.isEmpty {
                    Section { Text(notice).foregroundStyle(.orange) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("風・マーク記録")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完了", action: onClose).foregroundStyle(.orange)
                }
            }
            .onAppear {
                loadRows()
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--preview-wind-tab") { selectedLog = 1 }
                #endif
            }
        }
        .sheet(item: $history, onDismiss: { pendingDeletion = nil }) { kind in
            NavigationStack {
                let summaries = historySummaries(kind)
                List {
                    if summaries.isEmpty { Text("記録はありません").foregroundStyle(.secondary) }
                    ForEach(summaries.indices.reversed(), id: \.self) { index in
                        Button { pendingDeletion = index } label: {
                            HStack {
                                Text(summaries[index]).foregroundStyle(Color.primary)
                                Spacer()
                                Text("削除").foregroundStyle(.red)
                            }
                        }
                        .accessibilityIdentifier("\(kind.rawValue)-delete-\(index)")
                    }
                }
                .navigationTitle(kind.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarTrailing) {
                    Button("完了") { history = nil }.foregroundStyle(.orange)
                } }
                .alert("この記録を削除しますか？", isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ), presenting: pendingDeletion) { index in
                    Button("キャンセル", role: .cancel) { pendingDeletion = nil }
                    Button("削除", role: .destructive) {
                        deleteRecord(kind, index: index)
                        pendingDeletion = nil
                    }
                } message: { index in
                    if summaries.indices.contains(index) { Text(summaries[index]) }
                }
                .safeAreaInset(edge: .bottom) {
                    if !notice.isEmpty { Text(notice).font(.footnote).padding(8).foregroundStyle(.orange) }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func historySummaries(_ kind: LogKind) -> [String] {
        switch kind {
        case .mark:
            return markRows.map { "\($0.mark_tag)  \($0.date) \($0.time)" }
        case .wind:
            return windRows.map { "\($0.time)  \($0.wind_from_deg)° / \($0.wind_speed_kn) kn" }
        }
    }

    private func deleteRecord(_ kind: LogKind, index: Int) {
        switch kind {
        case .mark:
            guard markRows.indices.contains(index) else { return }
            var next = markRows
            next.remove(at: index)
            guard save(next, name: "mark-log.json") else { return }
            markRows = next
        case .wind:
            guard windRows.indices.contains(index) else { return }
            var next = windRows
            next.remove(at: index)
            guard save(next, name: "wind-log.json") else { return }
            windRows = next
        }
        notice = "記録を削除しました"
    }

    private func saveMark() {
        guard let location = freshLocation else { notice = "GPS位置を取得できません"; return }
        let tag = markTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { notice = "マーク名を入力してください"; return }
        let (date, time) = markDateTime()
        let next = markRows + [WindMarkPoint(date: date, time: time, mark_tag: tag,
                                              latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)]
        if save(next, name: "mark-log.json") {
            markRows = next
            markTag = ""
            editing = false
            notice = "マーク位置を保存しました"
        }
    }

    private func saveWind() {
        guard let location = freshLocation else { notice = "GPS位置を取得できません"; return }
        guard let direction = Double(windDirection), (0...360).contains(direction),
              let speed = Double(windSpeed), speed.isFinite, speed >= 0 else {
            notice = "風向は0〜360°、風速は0以上の数値を入力してください"
            return
        }
        let next = windRows + [WindObservation(time: windTime(), latitude: location.coordinate.latitude,
                                              longitude: location.coordinate.longitude, wind_from_deg: direction == 360 ? 0 : direction,
                                              wind_speed_kn: speed)]
        if save(next, name: "wind-log.json") { windRows = next; notice = "風を保存しました" }
    }

    private func loadRows() {
        let marksURL = dataDirectory()?.appendingPathComponent("mark-log.json")
        if let data = marksURL.flatMap({ try? Data(contentsOf: $0) }),
           let current = try? JSONDecoder().decode([WindMarkPoint].self, from: data) {
            markRows = current
        } else if let data = marksURL.flatMap({ try? Data(contentsOf: $0) }),
                  let legacy = try? JSONDecoder().decode([LegacyWindMarkPoint].self, from: data) {
            markRows = legacy.flatMap { old in
                let (date, time) = localDateTime(from: old.time)
                return [
                    WindMarkPoint(date: date, time: time, mark_tag: "A", latitude: old.mark_a_latitude, longitude: old.mark_a_longitude),
                    WindMarkPoint(date: date, time: time, mark_tag: "B", latitude: old.mark_b_latitude, longitude: old.mark_b_longitude)
                ]
            }
        } else { markRows = [] }

        windRows = load("wind-log.json", as: [WindObservation].self, empty: [WindObservation]())
            .map { WindObservation(time: localTime(from: $0.time), latitude: $0.latitude, longitude: $0.longitude,
                                   wind_from_deg: $0.wind_from_deg, wind_speed_kn: $0.wind_speed_kn) }
    }

    private var freshLocation: CLLocation? {
        guard let location = gps.location else { return nil }
        let age = Date().timeIntervalSince(location.timestamp)
        return age >= 0 && age <= 60 && location.horizontalAccuracy >= 0 ? location : nil
    }

    private func load<T: Decodable>(_ name: String, as type: T.Type, empty: T) -> T {
        guard let url = dataDirectory()?.appendingPathComponent(name),
              let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(type, from: data) else { return empty }
        return value
    }

    private func save<T: Encodable>(_ value: T, name: String) -> Bool {
        do {
            guard let url = dataDirectory()?.appendingPathComponent(name) else { throw CocoaError(.fileNoSuchFile) }
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
            return true
        } catch {
            notice = "保存に失敗しました: \(error.localizedDescription)"
            return false
        }
    }

    private func dataDirectory() -> URL? {
        guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let dir = docs.appendingPathComponent("wind-mark-logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func exportMarks() throws -> URL {
        let body = (["date,time,mark_tag,latitude,longitude"] + markRows.map {
            "\($0.date),\($0.time),\(csv($0.mark_tag)),\(number($0.latitude)),\(number($0.longitude))"
        }).joined(separator: "\n") + "\n"
        return try export(body, filename: "mark-log.csv")
    }

    private func exportWind() throws -> URL {
        let body = (["time,latitude,longitude,wind_from_deg,wind_speed_kn"] + windRows.map {
            "\($0.time),\(number($0.latitude)),\(number($0.longitude)),\(number($0.wind_from_deg)),\(number($0.wind_speed_kn))"
        }).joined(separator: "\n") + "\n"
        return try export(body, filename: "wind-log.csv")
    }

    private func export(_ text: String, filename: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shared-csv", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(filename)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }

    private func markDateTime() -> (String, String) {
        let date = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: date)
        formatter.dateFormat = "HH:mm:ss"
        return (day, formatter.string(from: date))
    }

    private func windTime() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: Date())
    }

    private func localDateTime(from value: String) -> (String, String) {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: value) ?? {
            parser.formatOptions = [.withInternetDateTime]
            return parser.date(from: value)
        }()
        guard let date else { return ("", value) }
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.timeZone = .current
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.timeZone = .current
        timeFormatter.dateFormat = "HH:mm:ss"
        return (dayFormatter.string(from: date), timeFormatter.string(from: date))
    }

    private func localTime(from value: String) -> String {
        if value.range(of: #"^\d{2}:\d{2}:\d{2}$"#, options: .regularExpression) != nil { return value }
        return localDateTime(from: value).1
    }

    private func csv(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") else { return value }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private func number(_ value: Double) -> String { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value) }

    private func coordinateText(_ coordinate: CLLocationCoordinate2D?) -> String {
        guard let c = coordinate else { return "GPS受信待ち" }
        return String(format: "%.6f, %.6f", locale: Locale(identifier: "en_US_POSIX"), c.latitude, c.longitude)
    }
}

private struct ShareLinkButton: View {
    let title: String
    let identifier: String
    let export: () throws -> URL
    @State private var file: ShareFile?
    @State private var exportError = false
    private struct ShareFile: Identifiable { let id = UUID(); let url: URL }

    var body: some View {
        Button {
            do { file = ShareFile(url: try export()) }
            catch { exportError = true }
        } label: {
            Label(title, systemImage: "square.and.arrow.up")
        }
        .foregroundStyle(.orange)
        .accessibilityIdentifier(identifier)
        .alert("CSVを共有できませんでした", isPresented: $exportError) { Button("OK", role: .cancel) {} }
        .sheet(item: $file) { item in
            WindMarkActivityView(items: [item.url])
        }
    }
}

private struct WindMarkActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
