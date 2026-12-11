import SwiftUI
#if DEBUG
import OSLog
#endif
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
    var date: String? = nil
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
    @State private var markNotice = ""
    @State private var windNotice = ""
    @State private var expiredFixTimestamp: Date?
    @State private var confirmClear = false
    @State private var selectedDay = ""
    @State private var deletingDay: String?
    @FocusState private var editing: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    private var doneButton: some View {
        Button {
            #if DEBUG
            Logger(subsystem: "com.goldenfalcons.sailinggps", category: "CompactParity").notice("Wind log Done action invoked")
            #endif
            onClose()
        } label: {
            Text("完了")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.orange)
        .accessibilityIdentifier("wind-mark-done")
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("風・マーク記録")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 72)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("wind-mark-title")
                if textSize < .xxLarge {
                    HStack {
                        Spacer(minLength: 0)
                        doneButton
                    }
                    .padding(.horizontal, 16)
                }
            }
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity)
            .background(.bar)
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
                        if !markNotice.isEmpty { Text(markNotice).foregroundStyle(.orange) }
                    }
                    Section("記録済み: \(markRows.count)件") {
                        ShareLinkButton(title: "マークCSVを共有", identifier: "share-marks", export: exportMarks)
                    }
                } else {
                    Section("風の記録") {
                        Text("記録位置: " + coordinateText(freshLocation?.coordinate))
                            .font(.footnote).foregroundStyle(freshLocation == nil ? .orange : .secondary)
                        HStack {
                            Text("風向（風上の方位）")
                            Spacer()
                            TextField("0–360", text: $windDirection).keyboardType(.decimalPad).accessibilityIdentifier("wind-direction")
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
                        if !windNotice.isEmpty { Text(windNotice).foregroundStyle(.orange) }
                    }
                    Section("記録済み: \(windRows.count)件") {
                        ShareLinkButton(title: "風CSVを共有", identifier: "share-wind", export: exportWind)
                    }
                }
                dateControls
                if !notice.isEmpty {
                    Section { Text(notice).foregroundStyle(.orange) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                loadRows()
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--preview-wind-tab") { selectedLog = 1 }
                #endif
            }
            if textSize >= .xxLarge {
                doneButton
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(.bar)
            }
        }
        .alert(deletingDay == nil ? "風・マークの記録を全削除しますか？" : "選んだ日の記録を削除しますか？",
               isPresented: $confirmClear) {
            Button("キャンセル", role: .cancel) {}
            Button(deletingDay == nil ? "全削除" : "削除", role: .destructive) {
                if let day = deletingDay { deleteRecords(on: day) }
                else { clearRecords() }
            }
        } message: {
            Text(deletingDay.map { "\($0) の風とマークだけを削除します。他の日・日付不明の記録・GPS航跡は残ります。" }
                 ?? "風とマークの記録をすべて削除します。保存済みのGPS航跡は残ります。")
        }
        .task(id: gps.location?.timestamp) {
            // Re-evaluate disabled controls when the last fix expires even if
            // Core Location stops sending updates.
            guard let timestamp = gps.location?.timestamp else { return }
            let remaining = timestamp.addingTimeInterval(60).timeIntervalSinceNow
            guard remaining > 0, remaining <= 60 else { return }
            do {
                try await Task.sleep(for: .seconds(remaining + 0.05))
            } catch { return }
            if !Task.isCancelled && gps.location?.timestamp == timestamp {
                expiredFixTimestamp = timestamp
            }
        }
        .preferredColorScheme(.dark)
    }

    private var days: [String] {
        Set(markRows.compactMap { recordDay($0.date, $0.time) }
            + windRows.compactMap { recordDay($0.date, $0.time) }).sorted(by: >)
    }

    private var dateControls: some View {
        Section("日付別の記録") {
            Menu {
                Button("日付を選択") { selectedDay = "" }
                ForEach(days, id: \.self) { day in
                    Button {
                        selectedDay = day
                    } label: {
                        if selectedDay == day { Label(day, systemImage: "checkmark") }
                        else { Text(day) }
                    }
                }
            } label: {
                HStack {
                    Text("日付").foregroundStyle(.primary)
                    Spacer()
                    Text(selectedDay.isEmpty ? "日付を選択" : selectedDay).foregroundStyle(.secondary)
                    Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
            .accessibilityLabel("日付")
            .accessibilityValue(selectedDay.isEmpty ? "日付を選択" : selectedDay)
            .disabled(days.isEmpty)
            .accessibilityIdentifier("wind-mark-day")
            if !selectedDay.isEmpty {
                let marks = markRows.filter { recordDay($0.date, $0.time) == selectedDay }.count
                let winds = windRows.filter { recordDay($0.date, $0.time) == selectedDay }.count
                Text("マーク \(marks)件・風 \(winds)件").foregroundStyle(.secondary)
            }
            if windRows.contains(where: { recordDay($0.date, $0.time) == nil })
                || markRows.contains(where: { recordDay($0.date, $0.time) == nil }) {
                Text("日付不明の記録は日付別削除の対象外です。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("選んだ日を削除", role: .destructive) {
                deletingDay = selectedDay
                confirmClear = true
            }
            .disabled(!days.contains(selectedDay))
            .accessibilityIdentifier("delete-wind-mark-day")
            Button("全削除", role: .destructive) {
                deletingDay = nil
                confirmClear = true
            }
            .disabled(markRows.isEmpty && windRows.isEmpty)
            .accessibilityIdentifier("clear-wind-mark")
        }
    }

    private func recordDay(_ date: String?, _ time: String) -> String? {
        if let date, date.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil {
            return date
        }
        let inferred = localDateTime(from: time).0
        return inferred.isEmpty ? nil : inferred
    }

    private func deleteRecords(on day: String) {
        guard days.contains(day), let directory = dataDirectory() else { return }
        do {
            let edits: [(URL, Data)] = try ["mark-log.json", "wind-log.json"].compactMap { name in
                let url = directory.appendingPathComponent(name)
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                let data = try Data(contentsOf: url)
                guard let rows = try JSONSerialization.jsonObject(with: data) as? [Any] else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let kept = rows.filter { entry in
                    guard let row = entry as? [String: Any] else { return true }
                    return recordDay(row["date"] as? String, row["time"] as? String ?? "") != day
                }
                return kept.count == rows.count ? nil : (url, try JSONSerialization.data(withJSONObject: kept))
            }
            for (url, data) in edits { try data.write(to: url, options: .atomic) }
            notice = "\(day) の記録を削除しました"
        } catch {
            notice = "日付別削除が完了しませんでした: \(error.localizedDescription)"
        }
        loadRows()
        if !days.contains(selectedDay) { selectedDay = "" }
    }

    private func clearRecords() {
        do {
            guard let directory = dataDirectory() else { throw CocoaError(.fileNoSuchFile) }
            let retired = directory.deletingLastPathComponent()
                .appendingPathComponent(".deleted-wind-mark-\(UUID().uuidString)", isDirectory: true)
            // Move the private log store as a unit, so the two logs never clear separately.
            try FileManager.default.moveItem(at: directory, to: retired)
            markRows = []
            windRows = []
            selectedDay = ""
            notice = "風・マークの記録を全削除しました"
            try? FileManager.default.removeItem(at: retired)
        } catch {
            notice = "全削除できませんでした: \(error.localizedDescription)"
        }
    }

    private func saveMark() {
        guard let location = freshLocation else { markNotice = "GPS位置を取得できません"; return }
        let tag = markTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else { markNotice = "マーク名を入力してください"; return }
        let (date, time) = markDateTime()
        let next = markRows + [WindMarkPoint(date: date, time: time, mark_tag: tag,
                                              latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)]
        if save(next, name: "mark-log.json") {
            markRows = next
            markTag = ""
            editing = false
            markNotice = "マーク位置を保存しました"
        }
    }

    private func saveWind() {
        guard let location = freshLocation else { windNotice = "GPS位置を取得できません"; return }
        guard let direction = Double(windDirection), (0...360).contains(direction),
              let speed = Double(windSpeed), speed.isFinite, speed >= 0 else {
            windNotice = "風向は0〜360°、風速は0以上の数値を入力してください"
            return
        }
        let (date, time) = markDateTime()
        let next = windRows + [WindObservation(date: date, time: time, latitude: location.coordinate.latitude,
                                              longitude: location.coordinate.longitude, wind_from_deg: direction == 360 ? 0 : direction,
                                              wind_speed_kn: speed)]
        if save(next, name: "wind-log.json") { windRows = next; windNotice = "風を保存しました" }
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

        // Keep the stored timestamp intact when another row is added or removed.
        // Legacy ISO timestamps are converted to local time only when rendered.
        windRows = load("wind-log.json", as: [WindObservation].self, empty: [WindObservation]())
    }

    private var freshLocation: CLLocation? {
        guard let location = gps.location, location.timestamp != expiredFixTimestamp else { return nil }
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
            "\(localTime(from: $0.time)),\(number($0.latitude)),\(number($0.longitude)),\(number($0.wind_from_deg)),\(number($0.wind_speed_kn))"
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
