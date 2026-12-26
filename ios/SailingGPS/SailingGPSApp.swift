import SwiftUI
#if DEBUG
import OSLog
#endif
import MapKit
import CoreLocation
import UniformTypeIdentifiers

struct Waypoint: Identifiable, Codable {
    var id = UUID()
    var name: String
    var latitude: Double
    var longitude: Double
    var note: String?
    var colorName: String?
    var markSymbol: String?
    var markText: String?
    var group: String? = "メインフォルダ"
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

private struct TrackListView: View {
    @ObservedObject var gps: GPSRecorder
    var onSelect: (URL) -> Void
    var onExport: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var revision = 0
    @State private var trackToDelete: URL?
    @State private var confirmTrackDelete = false
    @State private var trackDeleteError = false
    private var activeTrackName: String? {
        let marker = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("active-track.txt")
        return (try? String(contentsOf: marker, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func removeSelectedTrack() {
        guard let file = trackToDelete else { return }
        trackToDelete = nil
        guard file.lastPathComponent != activeTrackName else { trackDeleteError = true; return }
        do { try FileManager.default.removeItem(at: file); revision += 1 }
        catch { trackDeleteError = true }
    }
    private struct Summary: Identifiable {
        var id: URL { file }; let file: URL; let date: Date?; let points: Int; let coordinates:[CLLocationCoordinate2D]; let distance: Double; let duration: TimeInterval; let average: Double?; let maximum: Double?
    }
    private var summaries: [Summary] {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("tracks", isDirectory: true)
        var result = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []).filter { $0.pathExtension == "csv" }
        let legacy = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("track.csv")
        if FileManager.default.fileExists(atPath: legacy.path) { result.append(legacy) }
        return result.map { file in
            let rows = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(whereSeparator: { $0.isNewline }).compactMap { line -> (Date, CLLocation, Double?)? in
                let f=line.split(separator:","); guard f.count >= 5, let t=Double(f[0]), let lat=Double(f[1]), let lon=Double(f[2]) else { return nil }
                let altitude=Double(f[3]) ?? 0;let speed=Double(f[4]).flatMap{$0 >= 0 ? $0 : nil}
                return (Date(timeIntervalSince1970:t),CLLocation(coordinate:.init(latitude:lat,longitude:lon),altitude:altitude,horizontalAccuracy:0,verticalAccuracy:0,timestamp:Date(timeIntervalSince1970:t)),speed)
            }
            var distance=0.0
            for pair in zip(rows,rows.dropFirst()) { distance += pair.1.1.distance(from:pair.0.1) }
            let duration=rows.first.flatMap { first in rows.last.map { max(0,$0.0.timeIntervalSince(first.0)) } } ?? 0
            let speeds=rows.compactMap{$0.2}
            let average=duration > 0 ? distance/duration : nil
            return Summary(file:file,date:rows.first?.0,points:rows.count,coordinates:rows.map{$0.1.coordinate},distance:distance,duration:duration,average:average,maximum:speeds.max())
        }.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }
    var body: some View {
        let tracks = summaries
        let activeName = activeTrackName
        NavigationStack {
            List {
                if tracks.isEmpty { Text("保存済みの航跡はありません").foregroundStyle(.secondary) }
                ForEach(tracks) { s in
                    let active = activeName == s.file.lastPathComponent
                    HStack(alignment:.top,spacing:10) {
                        TrackThumbnail(points:s.coordinates).frame(width:76,height:82).clipShape(RoundedRectangle(cornerRadius:5))
                        VStack(alignment:.leading,spacing:6) {
                            HStack { Text(active ? "● 記録中" : (s.date.map{DateFormatter.localizedString(from:$0,dateStyle:.short,timeStyle:.short)} ?? s.file.deletingPathExtension().lastPathComponent)).font(.headline);if active { Spacer();Circle().fill(.green).frame(width:9,height:9) } }
                            Text("\(CoordinateInput.distance(s.distance,metric:false))   \(durationText(s.duration))   \(s.points) 点").font(.subheadline)
                            Text("平均 \(s.average.map{String(format:"%.1f",$0*1.943844)} ?? "--") kt   MAX \(s.maximum.map{String(format:"%.1f",$0*1.943844)} ?? "--") kt").font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button("地図") { onSelect(s.file);dismiss() }.buttonStyle(.bordered)
                                Button("GPX") { onExport(s.file);dismiss() }.buttonStyle(.bordered)
                                    .accessibilityIdentifier("track-gpx-\(s.file.lastPathComponent)")
                                if !active {
                                    Button("削除", role: .destructive) { trackToDelete = s.file; confirmTrackDelete = true }
                                        .buttonStyle(.bordered)
                                        .accessibilityIdentifier("track-delete-\(s.file.lastPathComponent)")
                                }
                            }
                        }
                    }.padding(.vertical,5)
                }
            }.id(revision).navigationTitle("航跡一覧（\(tracks.count)件）")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } } }
        }
        .alert("航跡を削除", isPresented: $confirmTrackDelete) {
            Button("キャンセル", role: .cancel) { trackToDelete = nil }
            Button("削除", role: .destructive) { removeSelectedTrack() }
        } message: {
            if let file = trackToDelete { Text(file.deletingPathExtension().lastPathComponent) }
        }
        .alert("航跡を削除できませんでした", isPresented: $trackDeleteError) {
            Button("OK", role: .cancel) {}
        }
    }
    private func durationText(_ value:TimeInterval)->String { let n=max(0,Int(value));return String(format:"%02d:%02d:%02d",n/3600,(n/60)%60,n%60) }
}

private struct TrackThumbnail: View {
    let points:[CLLocationCoordinate2D]
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color(red:0.03,green:0.28,blue:0.38)
                TrackPolyline(points:points).stroke(Color.pink,lineWidth:2.5)
            }.frame(width:proxy.size.width,height:proxy.size.height)
        }
    }
}
private struct TrackPolyline: Shape {
    let points:[CLLocationCoordinate2D]
    func path(in rect:CGRect)->Path {
        guard !points.isEmpty else{return Path()}
        let minLat=points.map(\.latitude).min() ?? 0,maxLat=points.map(\.latitude).max() ?? 0
        let minLon=points.map(\.longitude).min() ?? 0,maxLon=points.map(\.longitude).max() ?? 0
        let dx=max(maxLon-minLon,0.000001),dy=max(maxLat-minLat,0.000001)
        let scale=min((rect.width-10)/dx,(rect.height-10)/dy)
        let usedW=dx*scale,usedH=dy*scale,ox=(rect.width-usedW)/2,oy=(rect.height-usedH)/2
        var p=Path()
        for (i,c) in points.enumerated(){let pt=CGPoint(x:ox+(c.longitude-minLon)*scale,y:rect.height-oy-(c.latitude-minLat)*scale);if i==0{p.move(to:pt)}else{p.addLine(to:pt)}}
        return p
    }
}

extension Waypoint {
    var archiveEntry: WaypointArchive.Entry {
        let ui = UIColor(waypointColor(colorName)); var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        ui.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let color = String(format: "#%02X%02X%02X", Int((red*255).rounded()), Int((green*255).rounded()), Int((blue*255).rounded()))
        let mark = (markText?.isEmpty == false) ? "text:" + markText! : "symbol:" + (markSymbol ?? "flag.fill")
        return .init(id: id, name: name, latitude: latitude, longitude: longitude, mark: mark, color: color, note: note, group: group)
    }
    init(archive e: WaypointArchive.Entry) {
        self.init(id: e.id, name: e.name, latitude: e.latitude, longitude: e.longitude, note: e.note, colorName: e.color,
                  markSymbol: e.mark.hasPrefix("symbol:") ? String(e.mark.dropFirst(7)) : nil,
                  markText: e.mark.hasPrefix("text:") ? String(e.mark.dropFirst(5)) : nil, group: e.group)
    }
}

final class GPSRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var location: CLLocation?
    @Published var magneticHeading: Double?
    @Published var trueHeading: Double?
    @Published var headingAccuracy: Double = -1
    @Published var headingUpdatedAt:Date?
    private var foregroundActive = false
    @Published var recording = false
    @Published var recordingPaused = false
    @Published var track: [CLLocationCoordinate2D] = []
    @Published var recordedDistance = 0.0
    @Published var maximumSpeed = 0.0
    @Published var elapsedBeforeStart = 0.0
    @Published var recordingStartedAt: Date?
    private var previousRecordedLocation: CLLocation?
    func elapsed(at date: Date) -> Double { elapsedBeforeStart + (recordingStartedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0) }
    @Published var message = "記録を開始してください"
    @Published var showAlwaysLocationSettingsAlert = false
    @Published var recordingRecoveryMessage: String?
    @Published var waypoints: [Waypoint] = []
    @Published var library = MapLibrary()
    var defaultWaypointFolder:String { DefaultWaypointFolder.resolve(requested:UserDefaults.standard.string(forKey:"mainWaypointFolder"),folders:library.groups,waypointFolders:waypoints.compactMap(\.group)) }
    private struct LibraryDocument: Codable { var waypoints: [Waypoint]; var library: MapLibrary }
    @Published var quickWaypointID: UUID?
    @Published var savingCurrentWaypoint = false
    private var waypointTimeout: Timer?
    #if DEBUG && targetEnvironment(simulator)
    private var parityWindRecoveryAt: Date?
    #endif
    private let manager = CLLocationManager()
    private var pendingStart = false
    private var pendingNewTrack = false
    private var alwaysAuthorizationRequestAttempted = false
    private var handle: FileHandle?
    private let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private var activeSessionFile: URL { directory.appendingPathComponent("active-track.txt") }
    private var tracksDirectory: URL { directory.appendingPathComponent("tracks", isDirectory: true) }
    private var csv: URL {
        if let name = try? String(contentsOf: activeSessionFile, encoding: .utf8), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return tracksDirectory.appendingPathComponent(name.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: tracksDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "csv" }.max { a, b in
            let dateA = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let dateB = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return dateA == dateB ? a.lastPathComponent < b.lastPathComponent : dateA < dateB
        } ?? directory.appendingPathComponent("track.csv")
    }
    private var waypointFile: URL { directory.appendingPathComponent("waypoints.json") }

    private var libraryFile: URL { directory.appendingPathComponent("map-library-v2.json") }

    override init() {
        super.init()
        manager.delegate = self
        manager.headingOrientation = .portrait
        WatchNavigationBridge.shared.recordingCommandHandler = { [weak self] command in
            guard let self else { return false }
            switch command {
            case "start": self.start(newTrack: true)
            case "resume": self.start()
            case "pause": self.pause()
            case "stop": self.stop()
            default: return false
            }
            return true
        }
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.headingFilter = kCLHeadingFilterNone
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        if let data = try? Data(contentsOf: waypointFile), let saved = try? JSONDecoder().decode([Waypoint].self, from: data) { waypoints = saved }
        if let data = try? Data(contentsOf: libraryFile), let saved = try? JSONDecoder().decode(LibraryDocument.self, from: data) { waypoints = saved.waypoints; library = saved.library }
        waypoints=waypoints.map { item in var item=item;if (item.group ?? "").isEmpty { item.group="メインフォルダ" };return item }
        if FileManager.default.fileExists(atPath: activeSessionFile.path) {
            recordingRecoveryMessage = "前回の記録が未完了です。復旧を確認してください。"
            pendingStart = true
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingStart else { return }
            self.pendingStart = false; self.start()
        }
    }

    func preview(_ active: Bool) {
        foregroundActive = active
        guard !recording else { return }
        if !active { manager.stopUpdatingLocation(); manager.stopUpdatingHeading(); return }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization(); return }
        guard [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus) else { return }
        manager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
        log("Foreground GPS/compass preview (no recording)")
    }

    func start(newTrack: Bool = false) {
        guard !recording || newTrack else { return }
        if manager.authorizationStatus == .notDetermined {
            pendingNewTrack = newTrack
            pendingStart = true
            manager.requestWhenInUseAuthorization()
            return
        }
        if manager.authorizationStatus == .authorizedWhenInUse {
            pendingNewTrack = newTrack
            pendingStart = true
            alwaysAuthorizationRequestAttempted = false
            manager.requestAlwaysAuthorization()
            message = "画面OFF中も記録するため、位置情報を「常に許可」にしてください"
            return
        }
        guard manager.authorizationStatus == .authorizedAlways else {
            message = "設定で位置情報を「常に許可」にしてください"
            showAlwaysLocationSettingsAlert = true
            return
        }
        do {
            try FileManager.default.createDirectory(at: tracksDirectory, withIntermediateDirectories: true)
            let resumedName = !newTrack ? (try? String(contentsOf: activeSessionFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            let name: String
            if let resumedName, !resumedName.isEmpty {
                name = resumedName
            } else {
                let clock = ISO8601DateFormatter()
                clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let stamp = clock.string(from: Date()).replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
                var sequence = 0
                var candidate = "track-\(stamp)-0000.csv"
                while FileManager.default.fileExists(atPath: tracksDirectory.appendingPathComponent(candidate).path) {
                    sequence += 1
                    candidate = "track-\(stamp)-\(String(format: "%04d", sequence)).csv"
                }
                name = candidate
            }
            let sessionURL = tracksDirectory.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: sessionURL.path) { try Data().write(to: sessionURL) }
            if newTrack && (recording || recordingPaused) { stop() }
            try name.write(to: activeSessionFile, atomically: true, encoding: .utf8)
            let csv = sessionURL
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: csv.path)
            handle = try FileHandle(forWritingTo: csv)
            try handle?.seekToEnd()
            if let lastLine = (try? String(contentsOf: sessionURL, encoding: .utf8))?.split(whereSeparator: { $0.isNewline }).last(where: { $0 != "#session" }) {
                let fields = lastLine.split(separator:",")
                if fields.count >= 3, let timestamp=Double(fields[0]), let latitude=Double(fields[1]), let longitude=Double(fields[2]) {
                    previousRecordedLocation = CLLocation(coordinate:.init(latitude:latitude,longitude:longitude),altitude:fields.count>3 ? (Double(fields[3]) ?? 0) : 0,horizontalAccuracy:0,verticalAccuracy:0,timestamp:Date(timeIntervalSince1970:timestamp))
                }
            }
            try handle?.write(contentsOf: Data("#session\n".utf8))
            if newTrack {
                track.removeAll()
                recordedDistance = 0; maximumSpeed = 0; elapsedBeforeStart = 0
            }
            previousRecordedLocation = nil; recordingStartedAt = Date()
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            recording = true; recordingPaused = false
            WatchNavigationBridge.shared.setRecordingState(recording: true, paused: false)
            if CLLocationManager.significantLocationChangeMonitoringAvailable() { manager.startMonitoringSignificantLocationChanges() }
            manager.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
            message = "記録中（画面OFFでも継続）"
            log("Recording started")
        } catch { fail(error) }
    }

    func saveCurrentWaypoint() {
        guard !savingCurrentWaypoint else { return }
        if let point = location, point.horizontalAccuracy >= 0, abs(point.timestamp.timeIntervalSinceNow) < 30 {
            finishCurrentWaypoint(point)
            return
        }
        guard ![.denied, .restricted].contains(manager.authorizationStatus) else {
            message = "設定で位置情報の使用を許可してください"; return
        }
        savingCurrentWaypoint = true
        message = "現在地を取得しています"
        waypointTimeout = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            guard let self, self.savingCurrentWaypoint else { return }
            self.savingCurrentWaypoint = false
            self.message = "現在地を取得できません。屋外で再試行してください"
            self.log("Quick waypoint location timeout")
        }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        else { manager.requestLocation() }
    }

    private func finishCurrentWaypoint(_ point: CLLocation) {
        waypointTimeout?.invalidate(); waypointTimeout = nil
        savingCurrentWaypoint = false
        let waypoint = Waypoint(name: "現在地 \(waypoints.count + 1)", latitude: point.coordinate.latitude, longitude: point.coordinate.longitude, group: defaultWaypointFolder)
        add(waypoint)
        quickWaypointID = waypoint.id
        message = "\(waypoint.name) を「\(waypoint.group ?? defaultWaypointFolder)」に保存しました"
    }

    func pause() {
        guard recording else { return }
        elapsedBeforeStart = elapsed(at: Date()); recordingStartedAt = nil
        manager.stopUpdatingLocation(); manager.stopUpdatingHeading()
        do { try handle?.synchronize(); try handle?.close() } catch { fail(error) }
        handle = nil; recording = false; recordingPaused = true
        WatchNavigationBridge.shared.setRecordingState(recording: false, paused: true)
        message = "記録一時停止"; log("Recording paused"); preview(foregroundActive)
    }
    func stop() {
        pendingStart = false
        pendingNewTrack = false
        manager.stopUpdatingLocation(); manager.stopUpdatingHeading()
        manager.stopMonitoringSignificantLocationChanges()
        manager.allowsBackgroundLocationUpdates = false
        do { try handle?.synchronize(); try handle?.close() } catch { fail(error) }
        try? FileManager.default.removeItem(at: activeSessionFile)
        elapsedBeforeStart = elapsed(at: Date()); recordingStartedAt = nil
        handle = nil; recording = false; recordingPaused = false; message = "記録停止"; log("Recording stopped")
        WatchNavigationBridge.shared.setRecordingState(recording: false, paused: false)
        preview(foregroundActive)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        preview(foregroundActive)
        if savingCurrentWaypoint && manager.authorizationStatus != .notDetermined {
            if [.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus) { manager.requestLocation() }
            else {
                savingCurrentWaypoint = false; waypointTimeout?.invalidate()
                message = "位置情報の使用を許可してください"
            }
        }
        if pendingStart {
            switch manager.authorizationStatus {
            case .authorizedAlways:
                pendingStart = false
                alwaysAuthorizationRequestAttempted = false
                let requestedNewTrack = pendingNewTrack
                pendingNewTrack = false
                start(newTrack: requestedNewTrack)
            case .authorizedWhenInUse:
                if !alwaysAuthorizationRequestAttempted {
                    alwaysAuthorizationRequestAttempted = true
                    manager.requestAlwaysAuthorization()
                } else {
                    pendingStart = false
                    message = "画面OFF中の記録には「常に許可」が必要です。位置情報設定を変更してください"
                    showAlwaysLocationSettingsAlert = true
                }
            case .denied, .restricted:
                pendingStart = false
                message = "画面OFF中の記録には位置情報の「常に許可」が必要です"
                showAlwaysLocationSettingsAlert = true
            case .notDetermined:
                break
            @unknown default:
                break
            }
        }
        if recording && ![.authorizedAlways, .authorizedWhenInUse].contains(manager.authorizationStatus) { stop(); message = "位置情報の許可が解除されました" }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        headingUpdatedAt = newHeading.timestamp
        headingAccuracy = newHeading.headingAccuracy
        if newHeading.headingAccuracy >= 0 {
            magneticHeading = newHeading.magneticHeading
            trueHeading = newHeading.trueHeading >= 0 ? newHeading.trueHeading : nil
        } else {
            magneticHeading = nil
            trueHeading = nil
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        #if DEBUG && targetEnvironment(simulator)
        // A simulator may keep publishing a fix after simctl clears its override.
        // In the endpoint UI test only, let a genuine previous fix age naturally.
        if ProcessInfo.processInfo.arguments.contains("--test-start-line-fix-gap"),
           FileManager.default.fileExists(atPath: FileManager.default.temporaryDirectory
               .appendingPathComponent("parity-withhold-location").path) { return }
        // This test accepts a genuine simulated fix, lets it expire, then
        // resumes delivery; it never supplies a fake timestamp or UI state.
        let testWindGap = ProcessInfo.processInfo.arguments.contains("--test-wind-fix-gap")
        if testWindGap, let recovery = parityWindRecoveryAt, Date() < recovery { return }
        #endif
        for point in locations where point.horizontalAccuracy >= 0 && abs(point.timestamp.timeIntervalSinceNow) < 30 {
            location = point
            #if DEBUG && targetEnvironment(simulator)
            if testWindGap && parityWindRecoveryAt == nil {
                parityWindRecoveryAt = Date().addingTimeInterval(82)
                return
            }
            #endif
            if let alert=ZoneAlerts.shared.check(point,library:library,waypoints:waypoints) { message=alert }
            WatchNavigationBridge.shared.updateLocation(point)
            if savingCurrentWaypoint { finishCurrentWaypoint(point) }
            guard recording else { continue }
            if let previous = previousRecordedLocation {
                let gap = point.timestamp.timeIntervalSince(previous.timestamp)
                if gap > 30 { recordingRecoveryMessage = "GPS欠落: \(Int(gap))秒。航跡に空白があります。"; log("GPS gap \(gap)s") }
            }
            let row = "\(point.timestamp.timeIntervalSince1970),\(point.coordinate.latitude),\(point.coordinate.longitude),\(point.altitude),\(point.speed),\(point.course)\n"
            do { try handle?.write(contentsOf: Data(row.utf8)) } catch { stop(); fail(error); return }
            if let previous = previousRecordedLocation { recordedDistance += point.distance(from: previous) }
            previousRecordedLocation = point
            maximumSpeed = max(maximumSpeed, max(0, point.speed))
            track.append(point.coordinate)
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        savingCurrentWaypoint = false; waypointTimeout?.invalidate(); fail(error)
    }
    func add(_ waypoint: Waypoint) {
        var waypoint=waypoint
        waypoint.group=DefaultWaypointFolder.destination(explicit:waypoint.group,defaultFolder:defaultWaypointFolder)
        waypoints.append(waypoint); saveWaypoints()
        log("Waypoint added: \(CoordinateInput.format(waypoint.latitude, isLatitude: true)) \(CoordinateInput.format(waypoint.longitude, isLatitude: false))")
    }
    func upsert(_ waypoint: Waypoint) {
        if let index = waypoints.firstIndex(where: { $0.id == waypoint.id }) { waypoints[index] = waypoint; saveWaypoints(); log("Waypoint updated: " + waypoint.name) }
        else { add(waypoint) }
    }
    func upsertStartLineWaypoint(kind: String, coordinate: StartLineCoordinate) {
        guard coordinate.isValid, ["outer", "signal"].contains(kind) else { return }
        let isOuter = kind == "outer"
        let name = isOuter ? "アウターマーク" : "シグナルボート"
        let key = "startLine.\(kind).waypointID"
        let storedID = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:))
        let id = storedID ?? UUID()
        let waypoint = Waypoint(
            id: id,
            name: name,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            note: "スタートライン基準点",
            colorName: isOuter ? "#FFAA00" : "#00C8D7",
            markSymbol: isOuter ? "marine.buoy" : "sailboat.fill",
            group: defaultWaypointFolder
        )
        upsert(waypoint)
        UserDefaults.standard.set(id.uuidString, forKey: key)
    }
    func resetCounter() {
        recordedDistance = 0; maximumSpeed = 0; elapsedBeforeStart = 0
        previousRecordedLocation = nil; recordingStartedAt = recording ? Date() : nil
        log("Dashboard counter reset; saved track retained")
    }
    func remove(_ id: UUID) {
        library.features=library.features.map { f in var f=f;if f.waypointIDs.contains(id) { f.coordinates=f.points(waypoints.map(\.archiveEntry));f.waypointIDs=[] };return f }
        waypoints.removeAll { $0.id == id };saveWaypoints()
    }
    func exportWaypoints(_ items: [Waypoint]? = nil, features: [MapFeature] = [], format: String = "json") throws -> URL {
        let entries=(items ?? waypoints).map(\.archiveEntry)
        let data = try format == "json" ? WaypointArchive.encode(entries) : KmlArchive.encode(entries,features:features,kmz:format == "kmz")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SailingGPS-waypoints-\(UUID().uuidString).\(format)")
        try data.write(to:url,options:.atomic);log("Waypoints exported count=\(entries.count) features=\(features.count) format=\(format)");return url
    }
    func saveLibrary(_ items: [Waypoint], _ updated: MapLibrary) throws {
        let items=items.map { item in var item=item;if (item.group ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { item.group="メインフォルダ" };return item }
        try WaypointArchive.validate(items.map(\.archiveEntry));for f in updated.features { try f.validate() }
        try JSONEncoder().encode(LibraryDocument(waypoints:items,library:updated)).write(to:libraryFile,options:.atomic)
        waypoints=items;library=updated;log("Map library saved groups=\(updated.groups.count) features=\(updated.features.count)")
    }
    func importWaypoints(_ archive: KmlArchive.Import) throws -> (Int, Int) {
        let incoming=archive.waypoints.map { item in var item=item;if (item.group ?? "").isEmpty { item.group="メインフォルダ" };return item }
        let result = try WaypointArchive.merge(existing: waypoints.map(\.archiveEntry), incoming: incoming)
        var mapping: [UUID:UUID] = [:]
        for e in incoming { mapping[e.id]=result.entries.first(where:{$0.sameContent(e)})?.id ?? e.id }
        var updated=library
        for var feature in archive.features {
            feature.waypointIDs=feature.waypointIDs.map{mapping[$0] ?? $0}
            if updated.features.contains(where:{$0.name==feature.name && $0.kind==feature.kind && $0.group==feature.group && $0.radius==feature.radius && $0.points(result.entries)==feature.points(result.entries)}) { continue }
            if updated.features.contains(where:{$0.id==feature.id}) { feature.id=UUID() };updated.features.append(feature)
        }
        updated.groups=Array(Set(updated.groups + incoming.compactMap(\.group) + archive.features.map(\.group))).filter{!$0.isEmpty}.sorted()
        try saveLibrary(result.entries.map{Waypoint(archive:$0)},updated)
        log("Waypoints imported added=\(result.added) skipped=\(result.skipped) features=\(archive.features.count)")
        return (result.added,result.skipped)
    }
    private func saveWaypoints() { do { try saveLibrary(waypoints,library) } catch { fail(error) } }
    func loadTrack(_ file: URL) {
        DispatchQueue.global(qos:.userInitiated).async {
            let coords=((try? String(contentsOf:file,encoding:.utf8)) ?? "").split(whereSeparator:{$0.isNewline}).compactMap { line -> CLLocationCoordinate2D? in
                let f=line.split(separator:",");guard f.count>=3,let lat=Double(f[1]),let lon=Double(f[2]),(-90...90).contains(lat),(-180...180).contains(lon) else{return nil};return .init(latitude:lat,longitude:lon)
            }
            DispatchQueue.main.async { self.track=Array(coords.suffix(10000));self.message="航跡を表示中：\(file.deletingPathExtension().lastPathComponent)" }
        }
    }
    func export(source: URL? = nil) -> URL? {
        do {
            try handle?.synchronize()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Sailing-\(Int(Date().timeIntervalSince1970)).gpx")
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let output = try FileHandle(forWritingTo: url)
            defer { try? output.close() }
            func write(_ value: String) throws { try output.write(contentsOf: Data(value.utf8)) }
            try write("<?xml version=\"1.0\" encoding=\"UTF-8\"?><gpx version=\"1.1\" creator=\"SailingGPS\" xmlns=\"http://www.topografix.com/GPX/1/1\">")
            for wp in waypoints { try write("<wpt lat=\"\(wp.latitude)\" lon=\"\(wp.longitude)\"><name>\(escape(wp.name))</name><desc>\(escape(wp.note ?? ""))</desc></wpt>") }
            try write("<trk><name>Sailing track</name><trkseg>")
            let source=source ?? csv
            if FileManager.default.fileExists(atPath: source.path) {
                let input = try FileHandle(forReadingFrom: source)
                defer { try? input.close() }
                var pending = Data()
                let formatter = ISO8601DateFormatter()
                while let chunk = try input.read(upToCount: 65536), !chunk.isEmpty {
                    pending.append(chunk)
                    while let newline = pending.firstIndex(of: 10) {
                        let line = String(decoding: pending.prefix(upTo: newline), as: UTF8.self)
                        pending.removeSubrange(...newline)
                        if line == "#session" { try write("</trkseg><trkseg>"); continue }
                        let fields = line.split(separator: ",")
                        if fields.count >= 4, let time = Double(fields[0]), let lat = Double(fields[1]), let lon = Double(fields[2]), let alt = Double(fields[3]) {
                            try write("<trkpt lat=\"\(lat)\" lon=\"\(lon)\"><ele>\(alt)</ele><time>\(formatter.string(from: Date(timeIntervalSince1970: time)))</time></trkpt>")
                        }
                    }
                }
            }
            try write("</trkseg></trk></gpx>"); log("GPX exported"); return url
        } catch { fail(error); return nil }
    }
    private func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
    }
    private func fail(_ error: Error) { message = error.localizedDescription; log("Error: \(error.localizedDescription)") }
    func log(_ text: String) {
        let url = directory.appendingPathComponent("debug.log")
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        if let file = try? FileHandle(forWritingTo: url) {
            defer { try? file.close() }
            if ((try? file.seekToEnd()) ?? 0) > 1024 * 1024 { try? file.truncate(atOffset: 0); try? file.seek(toOffset: 0) }
            try? file.write(contentsOf: Data("\(Date()) \(text)\n".utf8))
        }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("metricUnits") private var metricUnits = false
    @State private var mapDraft: CLLocationCoordinate2D?
    @State private var mapDraftName = ""
    @State private var mapDraftPresented = false
    @State private var following = true
    @State private var mapFullScreen = false
    @State private var mapMetersPerCm = 200.0
    @StateObject private var gps = GPSRecorder()
    @AppStorage("displayMode") private var savedMode = 0
    @State private var activeMode: Int?
    // Use view state for routing; defaults only restore the last selected mode.
    // A defaults write must not be the sole trigger for replacing a full screen.
    private var mode: Int {
        get { activeMode ?? savedMode }
        nonmutating set {
            if newValue != 1 { mapFullScreen = false }
            activeMode = newValue
            savedMode = newValue
        }
    }
    private var modeBinding: Binding<Int> {
        Binding(get: { mode }, set: { mode = $0 })
    }
    @AppStorage("magneticHeadingMode") private var magnetic = true
    @State private var compassDialAngle = 0.0
    @State private var selected: UUID?
    @AppStorage("activeWaypointID") private var savedTarget = ""
    @State private var name = ""
    @State private var latitudeDegrees = ""
    @State private var latitudeMinutes = ""
    @State private var latitudeDirection = "N"
    @State private var longitudeDegrees = ""
    @State private var longitudeMinutes = ""
    @State private var longitudeDirection = "E"
    @State private var exported: URL?
    @State private var sharing = false
    @State private var importingWaypoints = false
    @State private var libraryPresented = false
    @State private var updateNoticeMessage = ""
    @State private var showUpdateNotice = false
    @State private var updateNoticeCheckedVersion = ""
    @State private var settings = false
    @State private var menuPresented = false
    @State private var modeSelectorPresented = false
    @State private var waypointListPresented = false
    @State private var trackListPresented = false
    @State private var waypointFolder = ""
    @AppStorage("mainWaypointFolder") private var savedMainWaypointFolder = ""
    private var waypointFolders: [String] { Array(Set(gps.library.groups + gps.waypoints.compactMap(\.group))).filter{!$0.isEmpty}.sorted() }
    private var mainWaypointFolder: String { DefaultWaypointFolder.resolve(requested:savedMainWaypointFolder,folders:gps.library.groups,waypointFolders:gps.waypoints.compactMap(\.group)) }
    @State private var editorDraft: Waypoint?
    @State private var mapOperationsCoordinate: CLLocationCoordinate2D?
    @State private var mapOperationsPresented = false
    @State private var navigationOptionsPresented = false
    @State private var nearestWaypoints = false
    @State private var navigationCandidate: Waypoint?
    @State private var confirmNavigation = false
    @State private var pendingNavigationEditor = false
    @AppStorage("showMapWaypoints") private var showMapWaypoints = true
    @AppStorage("showCourseLine") private var showCourseLine = true
    private var freshMagneticHeading: Double? {
        guard CLLocationManager.headingAvailable(), gps.headingAccuracy >= 0,
              let updated = gps.headingUpdatedAt, Date().timeIntervalSince(updated) >= 0,
              Date().timeIntervalSince(updated) <= 15 else { return nil }
        return gps.magneticHeading
    }
    private var freshTrueHeading: Double? {
        guard freshMagneticHeading != nil else { return nil }
        return gps.trueHeading
    }
    private var navigationReference: CoordinateInput.HeadingReading? {
        CoordinateInput.headingReference(preferGps: !magnetic, magnetic: freshMagneticHeading, trueHeading: freshTrueHeading, course: gps.location?.course, speed: gps.location?.speed)
    }
    private var instrumentNavigationReference: CoordinateInput.HeadingReading? {
        CoordinateInput.headingReference(preferGps: !instrumentMagnetic, magnetic: freshMagneticHeading, trueHeading: freshTrueHeading, course: gps.location?.course, speed: gps.location?.speed)
    }
    private var heading: Double? { instrumentNavigationReference?.heading }
    private var mapHeading: Double? { navigationReference?.trueHeading }
    private var speedUnit: String { metricUnits ? "km/h" : "knot" }
    @AppStorage("instrumentMagnetic") private var instrumentMagnetic=false
    @AppStorage("compassCenterRelative") private var compassCenterRelative=false
    @AppStorage("bottomCompassStyle") private var bottomCompassStyle="coordinates"
    @AppStorage("largeDecimal") private var largeDecimal=true
    @AppStorage("coordinateFormat") private var coordinateFormat="dm"
    @AppStorage("twelveHourClock") private var twelveHourClock=false
    @AppStorage("keepScreenAwake") private var keepScreenAwake=false
    @AppStorage("zeroSpeedThreshold") private var zeroSpeedThreshold=0.0
    @AppStorage("sailingSpeedHighlightEnabled") private var sailingSpeedHighlightEnabled=false
    @AppStorage("sailingSpeedTargetKnots") private var sailingSpeedTargetKnots=5.0
    @AppStorage("arrivalUsesAverage") private var arrivalUsesAverage=false
    @AppStorage("showETA") private var showETA=false
    private var speedText:String {
        #if DEBUG
        if let index=ProcessInfo.processInfo.arguments.firstIndex(of:"--preview-speed-value"), ProcessInfo.processInfo.arguments.count>index+1 {
            return ProcessInfo.processInfo.arguments[index+1]
        }
        #endif
        let factor = metricUnits ? 3.6 : 1.943844
        #if DEBUG
        if let index = ProcessInfo.processInfo.arguments.firstIndex(of: "--parity-speed-mps"),
           ProcessInfo.processInfo.arguments.indices.contains(index + 1) {
            let sample = Double(ProcessInfo.processInfo.arguments[index + 1])
            return InstrumentSettings.speedText(sample, factor: factor, zeroThreshold: zeroSpeedThreshold)
        }
        #endif
        return InstrumentSettings.speedText(gps.location?.speed, factor: factor, zeroThreshold: zeroSpeedThreshold)
    }
    private func displayCoordinate(_ value:Double,isLatitude:Bool)->String { InstrumentSettings.coordinate(value,isLatitude:isLatitude,format:coordinateFormat) }
    private func clock(_ date:Date)->String {
        let formatter=DateFormatter();formatter.locale=Locale(identifier:"en_US_POSIX");formatter.dateFormat=twelveHourClock ? "h:mm:ss a":"HH:mm:ss"
        return formatter.string(from:date)
    }
    private var target: Waypoint? { gps.waypoints.first { $0.id == selected } }
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
    private var ete: String {
        guard let target, let point = gps.location else { return "--:--:--" }
        let elapsed=gps.elapsed(at:Date())
        let speed=arrivalUsesAverage ? (elapsed>0 ? gps.recordedDistance/elapsed:nil):point.speed
        return InstrumentSettings.arrival(distance:point.distance(from:CLLocation(latitude:target.latitude,longitude:target.longitude)),speed:speed,now:Date(),eta:showETA,twelveHour:twelveHourClock)
    }
    private func bearing(to waypoint: Waypoint, from point: CLLocation) -> Double {
        let a = point.coordinate.latitude * .pi / 180
        let b = waypoint.latitude * .pi / 180
        let difference = (waypoint.longitude - point.coordinate.longitude) * .pi / 180
        return (atan2(sin(difference) * cos(b), cos(a) * sin(b) - sin(a) * cos(b) * cos(difference)) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
    private func coordinateFields(_ title: String, degrees: Binding<String>, minutes: Binding<String>, direction: Binding<String>, directions: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline)
            HStack {
                TextField("度", text: degrees).keyboardType(.numberPad).accessibilityLabel("\(title)の度")
                Text("°")
                TextField("分", text: minutes).keyboardType(.decimalPad).accessibilityLabel("\(title)の分")
                Text("′")
            }.textFieldStyle(.roundedBorder)
            Picker("\(title)の方向", selection: direction) {
                ForEach(directions, id: \.self) { value in Text(value).tag(value) }
            }.pickerStyle(.segmented)
        }
    }
    private var targetBearing: Double? {
        guard let target, let point = gps.location else { return nil }
        return bearing(to: target, from: point)
    }
    private var compassReferenceHeading: Double? { instrumentNavigationReference?.heading }
    private var targetDisplayBearing: Double? {
        guard let bearing = targetBearing else { return nil }
        guard let reference = instrumentNavigationReference, let trueHeading = reference.trueHeading else { return nil }
        return CoordinateInput.normalizeHeading(bearing - trueHeading + reference.heading)
    }
    private var relativeTargetClock: String {
        guard let bearing = targetBearing, let trueHeading = instrumentNavigationReference?.trueHeading else { return "—時方向" }
        let relative = CoordinateInput.normalizeHeading(bearing - trueHeading)
        let halfHourIndex = Int(floor((relative + 7.5) / 15)) % 24
        let hour = (halfHourIndex / 2) % 12
        let half = halfHourIndex % 2 == 1
        return "\(hour == 0 ? 12 : hour)時\(half ? "半" : "")方向"
    }
    private var relativeTargetDegrees: String {
        guard let bearing = targetBearing, let trueHeading = instrumentNavigationReference?.trueHeading else { return "—" }
        let relative = CoordinateInput.normalizeHeading(bearing - trueHeading)
        let signed = relative > 180 ? relative - 360 : relative
        let degrees = Int(abs(signed).rounded())
        if degrees == 0 { return "正面 0°" }
        if degrees == 180 { return "後方 180°" }
        return "\(signed > 0 ? "右" : "左") \(degrees)°"
    }
    private var targetBearingLabel: String {
        let north = instrumentNavigationReference?.magnetic == true ? "磁北" : "真北"
        return "\(north) \(targetDisplayBearing.map { String(format: "%.0f°", $0) } ?? "—")"
    }
    private var compass: some View {
        ZStack {
            Circle().stroke(.gray, lineWidth: 2)
            ZStack {
                ForEach(0..<36) { index in
                    Rectangle().fill(.gray).frame(width: 1, height: index % 3 == 0 ? 10 : 5).offset(y: -71).rotationEffect(.degrees(Double(index) * 10))
                }
                VStack { Text("北"); Spacer(); Text("南") }.padding(12)
                HStack { Text("西"); Spacer(); Text("東") }.padding(12)
            }.rotationEffect(.degrees(-compassDialAngle))
            if let targetAngle = targetDisplayBearing, compassReferenceHeading != nil {
                Image(systemName: "location.north.fill").font(.system(size: 28)).foregroundStyle(.green).offset(y: -55).rotationEffect(.degrees(targetAngle - compassDialAngle))
            }
            VStack(spacing: 2) {
                Text(compassCenterRelative ? "相対方位" : "目標方位").font(.caption2)
                Text(compassCenterRelative ? relativeTargetDegrees : (targetDisplayBearing.map { String(format: "%.0f°", $0) } ?? "—"))
                    .font(.system(size: 23, weight: .bold)).foregroundStyle(.green).minimumScaleFactor(0.65).lineLimit(1)
                Text(compassCenterRelative ? targetBearingLabel : (instrumentNavigationReference?.magnetic == true ? "磁北" : "真北"))
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(.gray).minimumScaleFactor(0.7).lineLimit(1)
            }
        }.frame(width: 154, height: 154)
        .animation(.linear(duration: 0.12), value: compassDialAngle)
        .onAppear { compassDialAngle = compassReferenceHeading ?? 0 }
        .onChange(of: compassReferenceHeading) { _, value in
            if let value { compassDialAngle = CoordinateInput.unwrapHeading(from: compassDialAngle, to: value) }
        }
    }
    private func reading(_ label: String, _ value: String) -> some View {
        VStack(spacing: 6) {
            Text(label).font(.caption).foregroundStyle(.gray)
            Text(value).font(.title2.bold().monospacedDigit()).minimumScaleFactor(0.5).lineLimit(2)
        }.frame(maxWidth: .infinity)
    }
    private var targetPanel: some View {
        GeometryReader { proxy in
            let dial = min(proxy.size.height, proxy.size.width * 0.45)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("目標", systemImage: "ruler").font(.caption2).foregroundStyle(.gray)
                    Text(targetDistance).font(.system(size: 21, weight: .bold)).minimumScaleFactor(0.4).lineLimit(1)
                    Label("方位", systemImage: "location.north").font(.caption2).foregroundStyle(.gray)
                    Text(relativeTargetClock).font(.system(size: 16, weight: .bold)).minimumScaleFactor(0.7).lineLimit(1)
                    Label(showETA ? "目標, ETA":"目標, ETE", systemImage: "clock").font(.caption2).foregroundStyle(.gray)
                    Text(ete).font(.system(size: 17, weight: .bold, design: .monospaced)).foregroundStyle(.orange).minimumScaleFactor(0.4).lineLimit(1)
                }.frame(width: proxy.size.width * 0.26, alignment: .leading)
                compass.scaleEffect(dial / 154).frame(width: dial, height: dial)
                VStack(spacing: 8) {
                    Button("目標") { navigationOptionsPresented = true }.font(.headline).foregroundStyle(.orange)
                        .frame(maxWidth: .infinity).overlay(RoundedRectangle(cornerRadius: 4).stroke(.orange))
                    Text(target?.name ?? "設定目標").font(.system(size: 23, weight: .bold)).foregroundStyle(target == nil ? .orange : .white).minimumScaleFactor(0.5).lineLimit(2)
                    if let target {
                        Text(displayCoordinate(target.latitude, isLatitude: true) + "\n" + displayCoordinate(target.longitude, isLatitude: false))
                            .font(.caption.monospacedDigit()).minimumScaleFactor(0.5).lineLimit(2)
                    }
                }.frame(maxWidth: .infinity)
            }.padding(.horizontal, 5).frame(height: proxy.size.height)
        }.overlay(RoundedRectangle(cornerRadius: 5).stroke(.gray))
    }
    private var targetDistance: String {
        guard let target, let point = gps.location else { return "---" }
        return CoordinateInput.distance(point.distance(from: CLLocation(latitude: target.latitude, longitude: target.longitude)), metric: metricUnits)
    }
    private var mapPanel: some View {
        ZStack(alignment: .bottom) {
            NavigationMapView(location: gps.location, heading: mapHeading, waypoints: gps.waypoints, library: gps.library, showWaypoints: showMapWaypoints, showCourse: showCourseLine, track: gps.track, isRecording: gps.recording && !gps.recordingPaused, selected: $selected, following: $following, metersPerCm: mapMetersPerCm, onMetersPerCmChanged: { mapMetersPerCm = $0 }, editWaypoint: { editorDraft = $0 }, createWaypoint: { coordinate in
                mapOperationsCoordinate = coordinate; mapOperationsPresented = true
            })
            .overlay(alignment: .trailing) {
                VStack(spacing: 4) {
                    Button { mapFullScreen.toggle() } label: {
                        Image(systemName: mapFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(.orange, in: RoundedRectangle(cornerRadius: 6))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mapFullScreen ? "地図の全画面表示を終了" : "地図を全画面表示")
                    .accessibilityIdentifier("map-fullscreen-toggle")
                    Button { mapMetersPerCm = max(12.5, mapMetersPerCm / 2) } label: { Image(systemName: "plus") }
                        .accessibilityLabel("地図を拡大").disabled(mapMetersPerCm <= 12.5)
                    Button { mapMetersPerCm = min(6400, mapMetersPerCm * 2) } label: { Image(systemName: "minus") }
                        .accessibilityLabel("地図を縮小").disabled(mapMetersPerCm >= 6400)
                }.font(.title2).tint(.orange).buttonStyle(.borderedProminent).padding(8)
            }
            HStack {
                Button { following = true } label: { Image(systemName: "location.north.fill") }
                    .accessibilityLabel("現在地へ追従")
                Spacer()
                Text("長押しで地図操作").font(.caption2).padding(4).background(.black.opacity(0.5)).foregroundStyle(.white)
            }.font(.title3).tint(.black).buttonStyle(.borderedProminent).padding(8)
        }
    }
    private var appVersionText: String {
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
        let build=Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""
        return "Sailing GPS \(version) · build \(build)"
    }
    private var waypointEditor: some View {
        NavigationStack {
            Form {
                Section("表示") {
                    Picker("単位", selection: $metricUnits) { Text("knot / nm").tag(false); Text("km/h / m・km").tag(true) }
                        .accessibilityIdentifier("settings-speed-unit")
                    Picker("モード", selection: modeBinding) { Text("スピードメーター").tag(0); Text("ナビゲーション").tag(1); Text("セーリング").tag(2); Text("タイマー").tag(3); Text("シグナル").tag(4) }
                    Toggle("端末の向きで追従", isOn: $magnetic)
                    Text("OFFではGPS進行方位で追従します").font(.caption)
                    Picker("計器の方位", selection: $instrumentMagnetic) {
                        Text("GPS進路・真北").tag(false)
                        Text("磁気コンパス・磁北").tag(true)
                    }
                    Picker("コンパス中央の表示", selection: $compassCenterRelative) {
                        Text("絶対方位").tag(false)
                        Text("相対方位（左右）").tag(true)
                    }
                    Text("地図の追従方位、計器の北基準、中央の方位表示は個別に選べます").font(.caption)
                }
                DetailedSettingsView(gps:gps)
                Section("ウェイポイント") {
                    Picker("デフォルトの保存先", selection: Binding(get: { mainWaypointFolder }, set: { savedMainWaypointFolder = $0 })) {
                        ForEach(waypointFolders, id: \.self) { folder in
                            Text(folder + (folder == mainWaypointFolder ? " ★デフォルト" : "")).tag(folder)
                        }
                    }
                    Text("現在地WP・新規ウェイポイントの保存先：\(mainWaypointFolder)").font(.caption)
                    Text("既存のウェイポイントは移動しません。個別の編集画面で保存フォルダを変更できます。").font(.caption)
                }
                Section("GPS") {
                    reading("GPS精度", gps.location.map { String(format: "±%.0f m", $0.horizontalAccuracy) } ?? "—")
                    Text(gps.message).font(.caption)
                }
                Section("アプリ") { Text(appVersionText) }
            }.navigationTitle("設定").toolbar { Button("完了") { settings = false } }
        }.tint(.orange).preferredColorScheme(.dark)
    }
    private func makeDraft(_ coordinate: CLLocationCoordinate2D? = nil) -> Waypoint {
        let coordinate = coordinate ?? gps.location?.coordinate ?? CLLocationCoordinate2D(latitude: 0, longitude: 0)
        return Waypoint(name: Date.now.formatted(date: .numeric, time: .shortened), latitude: coordinate.latitude, longitude: coordinate.longitude, group: mainWaypointFolder)
    }
    private var waypointList: some View {
        NavigationStack {
            List {
                Button { selected = nil; savedTarget = "__none__"; waypointListPresented = false } label: {
                    HStack { Text("目標なし"); Spacer(); if selected == nil { Image(systemName: "checkmark") } }
                }
                Picker("フォルダ",selection:$waypointFolder) { ForEach(waypointFolders,id:\.self){Text($0 + ($0 == mainWaypointFolder ? " ★デフォルト" : "")).tag($0)} }
                Text("現在地WPの保存先：\(mainWaypointFolder)").font(.caption).foregroundStyle(.orange)
                Button(waypointFolder == mainWaypointFolder ? "このフォルダがデフォルトです" : "このフォルダをデフォルトにする") { savedMainWaypointFolder=waypointFolder }.disabled(waypointFolder.isEmpty || waypointFolder == mainWaypointFolder)
                if orderedWaypoints.filter({($0.group ?? "")==waypointFolder}).isEmpty { Text("このフォルダにウェイポイントはありません") }
                ForEach(orderedWaypoints.filter{($0.group ?? "")==waypointFolder}) { wp in
                    HStack {
                        Button {
                            waypointListPresented = false; proposeNavigation(wp)
                        } label: {
                            VStack(alignment: .leading) {
                                HStack {
                                    if let text = wp.markText, !text.isEmpty { Text(text) }
                                    else { WaypointMarkIcon(symbol: wp.markSymbol ?? "flag.fill") }
                                    Text(wp.name)
                                    if selected == wp.id { Image(systemName: "checkmark") }
                                }.foregroundStyle(waypointColor(wp.colorName))
                                Text(CoordinateInput.format(wp.latitude, isLatitude: true) + " / " + CoordinateInput.format(wp.longitude, isLatitude: false)).font(.caption)
                            }
                        }
                        Spacer()
                        Button("編集") {
                            waypointListPresented = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { editorDraft = wp }
                        }.buttonStyle(.borderless)
                    }.swipeActions { Button("削除", role: .destructive) { gps.remove(wp.id) } }
                }
            }.navigationTitle(nearestWaypoints ? "目標・近い順" : "ウェイポイント・最近")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完了") { waypointListPresented = false } }
                    ToolbarItem(placement: .primaryAction) { Button { waypointListPresented = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { editorDraft = makeDraft() } } label: { Image(systemName: "plus") } }
                }
        }.tint(.orange).preferredColorScheme(.dark)
    }
    private var orderedWaypoints: [Waypoint] {
        if nearestWaypoints, let point = gps.location {
            return gps.waypoints.sorted { point.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) < point.distance(from: CLLocation(latitude: $1.latitude, longitude: $1.longitude)) }
        }
        return Array(gps.waypoints.reversed())
    }
    private func proposeNavigation(_ waypoint: Waypoint) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { navigationCandidate = waypoint; confirmNavigation = true }
    }
    private func operationButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.subheadline.bold()).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 62).padding(5)
            .foregroundStyle(.white).background(Color(white: 0.18)).overlay(RoundedRectangle(cornerRadius: 4).stroke(.orange)) }
    }
    private var mapOperations: some View {
        VStack(spacing: 5) {
            HStack {
                VStack(alignment: .leading) {
                    Text("地図の操作").font(.headline)
                    if let coordinate = mapOperationsCoordinate { Text(CoordinateInput.format(coordinate.latitude, isLatitude: true) + ", " + CoordinateInput.format(coordinate.longitude, isLatitude: false)).font(.caption.monospacedDigit()) }
                }
                Spacer(); Button { mapOperationsPresented = false } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.orange) }
            }
            HStack {
                operationButton("ここにウェイポイントを作成") { mapOperationsPresented = false; if let coordinate = mapOperationsCoordinate { editorDraft = makeDraft(coordinate) } }
                operationButton("座標をコピー") { if let coordinate = mapOperationsCoordinate { UIPasteboard.general.string = CoordinateInput.format(coordinate.latitude, isLatitude: true) + ", " + CoordinateInput.format(coordinate.longitude, isLatitude: false) }; mapOperationsPresented = false }
            }
            HStack {
                operationButton(showMapWaypoints ? "ウェイポイントを非表示" : "ウェイポイントを表示") { showMapWaypoints.toggle(); mapOperationsPresented = false }
                operationButton(showCourseLine ? "進路ラインを隠す" : "進路ラインを表示") { showCourseLine.toggle(); mapOperationsPresented = false }
            }
        }.padding(8).background(Color(white: 0.08).opacity(0.97)).overlay(RoundedRectangle(cornerRadius: 8).stroke(.orange)).padding(4)
    }
    private var navigationOptions: some View {
        VStack(spacing: 5) {
            HStack { Text("ナビゲーションのオプション").font(.headline); Spacer(); Button { navigationOptionsPresented = false } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.orange) } }
            HStack {
                operationButton("新規ウェイポイント") { navigationOptionsPresented = false; pendingNavigationEditor = true; editorDraft = makeDraft() }
                operationButton("既存ウェイポイント\n（近い順）") { navigationOptionsPresented = false; nearestWaypoints = true; waypointListPresented = true }
            }
            HStack {
                operationButton("既存ウェイポイント\n（最近）") { navigationOptionsPresented = false; nearestWaypoints = false; waypointListPresented = true }
                operationButton("目標なし") { navigationOptionsPresented = false; selected = nil; savedTarget = "__none__" }
            }
        }.padding(8).background(Color(white: 0.08).opacity(0.97)).overlay(RoundedRectangle(cornerRadius: 8).stroke(.orange)).padding(4)
    }
    private func menuAction(_ action: () -> Void) { menuPresented = false; action() }
    private func menuTile(_ title: String, detail: String = "", done: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Text(title).font(.headline).multilineTextAlignment(.center).foregroundStyle(.white)
                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.gray).multilineTextAlignment(.center) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(6).background(.black.opacity(0.93))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(done ? Color.green : .orange))
        }
    }
    private var navigationMenu: some View {
        GeometryReader { proxy in
            if modeSelectorPresented {
                VStack(spacing: 7) {
                    HStack {
                        Text("モード選択").font(.title2.bold()).foregroundStyle(.white)
                        Spacer()
                        Button("キャンセル") { modeSelectorPresented = false }.foregroundStyle(.orange)
                    }
                    let names = ["スピードメーター","ナビゲーション","セーリング","タイマー","シグナル","風・マーク記録"]
                    let descriptions = ["SOG速度を大きく表示","地図・目標方位・距離","SOG・COG・目標方位を大きく表示","スタートまでの時間を計測","旗の順序と合図音を表示","風向・風速とA/Bマーク位置をCSVに記録"]
                    ForEach(0..<names.count, id: \.self) { index in
                        menuTile(names[index], detail: descriptions[index], done: mode == index) {
                            mode = index
                            modeSelectorPresented = false
                            menuPresented = false
                        }
                    }
                    menuTile("戻る", done: true) { modeSelectorPresented = false }
                }.padding(8)
            } else {
                HStack(spacing: proxy.size.width * 0.12) {
                    VStack(spacing: 5) {
                        menuTile("新規追跡", detail: "新しいカウンターで記録") { menuAction { gps.start(newTrack: true) } }
                        menuTile(gps.recording ? "カウンターを一時停止" : "カウンターを再開") { menuAction { gps.recording ? gps.pause() : gps.start() } }
                        menuTile("カウンターをリセット", detail: "保存した航跡は保持") { menuAction { gps.resetCounter() } }
                        menuTile("地点・グループ・エリア", detail: "入出力・円・囲み・直線") { menuAction { libraryPresented = true } }
                        menuTile("WPインポート", detail: "既存の地点を残して追加") { menuAction { importingWaypoints = true } }
                        menuTile("追跡・GPX出力") { menuAction { exported = gps.export(); sharing = exported != nil } }
                        menuTile("航跡一覧", detail: "保存済み記録を確認") { menuAction { trackListPresented = true } }
                        menuTile("設定") { menuAction { settings = true } }
                        menuTile("モード", detail: "現在のモード・一覧から選択") { modeSelectorPresented = true }
                            .accessibilityIdentifier("dashboard-mode-picker")
                    }
                    VStack(spacing: 5) {
                        menuTile("新規ウェイポイント") { menuAction { editorDraft = makeDraft() } }
                        menuTile("目標", detail: target?.name ?? "未設定") { menuAction { navigationOptionsPresented = true } }
                        menuTile("📍 ウェイポイント", detail: "一覧・編集・削除") { menuAction { waypointListPresented = true } }
                        menuTile("現在地に打つ", detail:"保存先：\(mainWaypointFolder)") { menuAction { gps.saveCurrentWaypoint() } }
                        menuTile("完了", done: true) { menuPresented = false }
                            .accessibilityIdentifier("dashboard-menu-done")
                    }
                }.padding(4)
            }
        }.background(Color.black)
    }
    private var topControls: some View {
        HStack(spacing: 12) {
            Button { gps.saveCurrentWaypoint() } label: { Image(systemName: "mappin.and.ellipse") }
                .accessibilityLabel("現在地をウェイポイント保存").disabled(gps.savingCurrentWaypoint)
            Spacer()
            if mode == 0 { Text(speedUnit).font(.title2.bold()) }
            Spacer()
            recordingControls
        }.font(.title2).foregroundStyle(.orange).padding(.horizontal, 12).padding(.vertical, 6)
            .background(mode == 0 ? Color.black : Color.black.opacity(0.25))
    }
    private var recordingControls: some View {
        HStack(spacing: 8) {
            if gps.recording {
                Button { gps.pause() } label: { Image(systemName: "pause.circle.fill").foregroundStyle(.orange) }.accessibilityLabel("GPS記録を一時停止")
                Button { gps.stop() } label: { Image(systemName: "stop.circle.fill").foregroundStyle(.red) }.accessibilityLabel("GPS記録を終了")
            } else if gps.recordingPaused {
                Button { gps.start() } label: { Image(systemName: "play.circle.fill").foregroundStyle(.green) }.accessibilityLabel("GPS記録を再開")
                Button { gps.stop() } label: { Image(systemName: "stop.circle.fill").foregroundStyle(.red) }.accessibilityLabel("GPS記録を終了")
            } else {
                Button { gps.start(newTrack: true) } label: { Image(systemName: "record.circle").foregroundStyle(.red) }.accessibilityLabel("新しいGPS記録を開始")
            }
        }
    }
    private func instrument(_ value: String, label: String, size: CGFloat = 25) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.system(size: size, weight: .bold, design: .monospaced)).minimumScaleFactor(0.45).lineLimit(1)
            Text(label).font(.caption2).foregroundStyle(.gray).lineLimit(1)
        }.frame(maxWidth: .infinity)
    }
    private func duration(_ seconds: Double) -> String {
        let value = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
    }
    private var pace: String {
        guard let speed = gps.location?.speed, speed > 0.25 else { return "--" }
        return duration((metricUnits ? 1000 : 1852) / speed)
    }
    private var instruments: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = gps.elapsed(at: context.date)
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 5) {
                    VStack(spacing: 2) {
                        Image(systemName: "location.fill").foregroundStyle(gpsQualityColor(for:gps.location))
                        Text("GPS").font(.caption2).foregroundStyle(gpsQualityColor(for:gps.location))
                    }
                    if mode == 1 {
                        instrument(duration(elapsed), label: "追跡タイマー", size: 26)
                        instrument(CoordinateInput.distance(gps.recordedDistance, metric: metricUnits), label: "追跡距離")
                    } else {
                        instrument(elapsed > 0 ? String(format: "%.1f", gps.recordedDistance / elapsed * (metricUnits ? 3.6 : 1.943844)) : "--", label: "平均速度 / " + speedUnit)
                        instrument(String(format: "%.1f", gps.maximumSpeed * (metricUnits ? 3.6 : 1.943844)), label: "MAX / " + speedUnit)
                    }
                    dashboardMenuButton(label: "ウェイポイント・設定メニュー", font: .title)
                }
                HStack(alignment: .bottom, spacing: 4) {
                    instrument(gps.location.map { String(format: "%.0f", $0.altitude) } ?? "--", label: "高度 m")
                    instrument(pace, label: metricUnits ? "ペース / km" : "ペース / 海里", size: 19)
                    instrument(speedText, label: "SOG · " + speedUnit)
                    instrument(clock(context.date), label: "時間", size: 23)
                }
            }.padding(8).frame(maxHeight: .infinity)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.gray))
        }
    }
    private var modeTitle: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button { mode = mode < 3 ? mode + 1 : 0 } label: {
                Text(["スピードメーター","ナビゲーション","セーリング","タイマー","シグナル","風・マーク記録"][min(max(mode, 0), 5)])
                    .font(.system(size: 29, weight: .medium)).minimumScaleFactor(0.6).lineLimit(1).foregroundStyle(.orange)
            }.buttonStyle(.plain).accessibilityLabel("モード切替")
                .accessibilityValue(["スピードメーター","ナビゲーション","セーリング","タイマー","シグナル","風・マーク記録"][min(max(mode, 0), 5)])
            HStack(spacing: 4) {
                Circle().fill(gps.recording ? Color.green : (gps.recordingPaused ? Color.orange : Color.gray)).frame(width: 8, height: 8)
                Text(gps.recording ? "記録中" : (gps.recordingPaused ? "一時停止" : "停止中"))
                    .font(.caption2).foregroundStyle(gps.recording ? Color.green : (gps.recordingPaused ? Color.orange : Color.secondary))
            }.accessibilityElement(children: .combine)
        }.padding(.horizontal, 5)
    }
    private var positionReadings: some View {
        Group {
            if bottomCompassStyle == "numericTape" {
                NumericCompassTape(heading: heading, label: instrumentMagnetic && freshMagneticHeading == nil ? "磁気コンパス利用不可" : (instrumentMagnetic ? "磁気コンパス" : "GPS進行方位"))
            } else {
                HStack(spacing: 5) {
                    VStack(spacing: 1) {
                        Text(instrumentMagnetic && freshMagneticHeading == nil ? "磁気コンパス利用不可" : (instrumentNavigationReference?.magnetic == true ? "コンパス（磁）" : "GPS進行方位"))
                            .font(.caption2).foregroundStyle(instrumentMagnetic && freshMagneticHeading == nil ? .red : .gray)
                        Text(heading.map { String(format: "%.0f°", $0) } ?? "---")
                            .font(.system(size: 45, weight: .medium, design: .monospaced)).minimumScaleFactor(0.5).lineLimit(1)
                    }.frame(maxWidth: .infinity)
                    Rectangle().fill(.orange).frame(width: 1)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(gps.location.map { displayCoordinate($0.coordinate.latitude, isLatitude:true) } ?? "---")
                        Text(gps.location.map { displayCoordinate($0.coordinate.longitude, isLatitude:false) } ?? "---")
                    }.font(.system(size: 23, weight: .bold, design: .monospaced)).minimumScaleFactor(0.5).lineLimit(1).frame(maxWidth: .infinity)
                        .foregroundStyle(.white)
                }.padding(.horizontal, 5).overlay(alignment: .top) { Rectangle().fill(.gray).frame(height: 1) }
            }
        }
    }

    private func gpsQualityColor(for point:CLLocation?) -> Color {
        guard let point else { return .red }
        let age=Date().timeIntervalSince(point.timestamp)
        guard age.isFinite, (0...15).contains(age) else { return .red }
        if point.horizontalAccuracy >= 0 && point.horizontalAccuracy <= 15 { return .green }
        if point.horizontalAccuracy <= 50 { return .yellow }
        return .red
    }
    private var focusTargetBearing:Double? {
        guard let target,let point=gps.location,point.distance(from:CLLocation(latitude:target.latitude,longitude:target.longitude))>1 else {return nil}
        return targetBearing
    }
    private var focusDashboard:some View {
        TimelineView(.periodic(from:.now,by:1)) { _ in
            let age=gps.location.map{Date().timeIntervalSince($0.timestamp)} ?? .infinity
            let fresh=age>=0 && age<=15
            let compassFresh=gps.headingUpdatedAt.map{(-5...15).contains(Date().timeIntervalSince($0))} ?? false
            let reading=InstrumentHeading.resolve(course:InstrumentSettings.course(gps.location?.course,speed:gps.location?.speed,age:age),speed:fresh ? gps.location?.speed:nil,magneticHeading:compassFresh ? gps.magneticHeading:nil,trueHeading:compassFresh ? gps.trueHeading:nil,magnetic:instrumentMagnetic)
            let targetValue=InstrumentHeading.bearing(fresh ? focusTargetBearing:nil,magnetic:instrumentMagnetic,declination:InstrumentHeading.declination(magnetic:compassFresh ? gps.magneticHeading:nil,trueHeading:compassFresh ? gps.trueHeading:nil))
            let distance=gps.location.flatMap { point in target.map { wp in
                let meters=point.distance(from:CLLocation(latitude:wp.latitude,longitude:wp.longitude))
                return String(format:"%.2f",meters/(metricUnits ? 1000 : 1852))
            }} ?? "—"
            let currentDisplaySpeed=Double(speedText)
            let targetDisplaySpeed=sailingSpeedTargetKnots * (metricUnits ? 1.852 : 1)
            let band=InstrumentSettings.sailingSpeedBand(current:fresh ? currentDisplaySpeed:nil,target:targetDisplaySpeed,enabled:sailingSpeedHighlightEnabled)
            let speedColor:Color = {
                switch band {
                case .belowTarget: return .yellow
                case .approximatelyTarget: return .white
                case .aboveTarget: return .green
                case .unavailable: return .white
                }
            }()
            FocusDashboardView(speed:fresh ? speedText:"—",speedColor:speedColor,course:reading?.value,isCompass:reading?.compass ?? false,targetBearing:targetValue,targetRelativeAngle:targetValue.flatMap { bearing in reading.map { CoordinateInput.normalizeHeading(bearing - $0.value) } },targetDistance:distance,metricUnits:metricUnits,unit:speedUnit,mode:modeBinding,magnetic:$instrumentMagnetic,recording:gps.recording,recordingPaused:gps.recordingPaused,startRecording:{gps.start(newTrack:true)},pauseRecording:{gps.pause()},resumeRecording:{gps.start()},stopRecording:{gps.stop()},chooseTarget:{navigationOptionsPresented=true},openMenu:{menuPresented=true})
        }
    }
    private func dashboardMenuButton(label: String = "メニュー", font: Font = .caption) -> some View {
        Button { menuPresented = true } label: {
            Image(systemName: "line.3.horizontal")
                .font(font)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.orange)
        .accessibilityLabel(label)
        .accessibilityIdentifier("dashboard-menu")
    }
    private var startTimerDashboard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                modeTitle
                recordingControls
                dashboardMenuButton()
            }.font(.caption)
            StartTimerPanel(
                location: gps.location,
                metric: metricUnits,
                onRegisterWaypoint: { kind, coordinate in gps.upsertStartLineWaypoint(kind: kind, coordinate: coordinate) }
            )
        }.padding(8).background(.black).preferredColorScheme(.dark)
    }
    private var signalDashboard: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                modeTitle
                recordingControls
                dashboardMenuButton()
            }.font(.caption)
            SignalTimerPanel()
        }.padding(8).background(.black).preferredColorScheme(.dark)
    }
    private var dashboard: some View {
        GeometryReader { geometry in
            let height = max(620, geometry.size.height)
            if mode == 2 { focusDashboard }
            else if mode == 3 { startTimerDashboard }
            else if mode == 4 { signalDashboard }
            else { ScrollView {
                VStack(spacing: 6) {
                    ZStack(alignment: .top) {
                        if mode == 1 { mapPanel }
                        else {
                            SevenSegmentSpeed(text: speedText, largeDecimal:largeDecimal).padding(.horizontal, 12).padding(.top, 48).padding(.bottom, 12)
                        }
                        if !mapFullScreen { topControls }
                    }.frame(height: mapFullScreen && mode == 1 ? geometry.size.height : height * 0.39)
                    if !mapFullScreen {
                        targetPanel.frame(height: height * 0.205).padding(.horizontal, 3)
                        modeTitle.frame(height: 40)
                        instruments.frame(height: height * 0.205).padding(.horizontal, 3)
                        positionReadings.frame(height: height * 0.11)
                    }
                }.frame(minHeight: geometry.size.height)
            }.scrollIndicators(.hidden)
                .scrollDisabled(mapFullScreen && mode == 1) }
        }.background(.black).foregroundStyle(.white).preferredColorScheme(.dark)
    }
    private var navigationDashboard: some View {
        Group {
            if mode == 5 {
                // The full-screen record editor owns all touches while open.
                WindMarkLogView(gps: gps, onClose: {
                    mapOperationsPresented = false
                    navigationOptionsPresented = false
                    modeSelectorPresented = false
                    menuPresented = false
                    mode = 0
                    #if DEBUG
                    Logger(subsystem: "com.goldenfalcons.sailinggps", category: "CompactParity").notice("Dashboard mode after Wind Done: \(mode, privacy: .public)")
                    #endif
                })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ZStack(alignment: .bottom) {
                    dashboard
                        .opacity(menuPresented ? 0 : 1)
                        .allowsHitTesting(!menuPresented)
                        .accessibilityHidden(menuPresented)
                    if mapOperationsPresented { mapOperations }
                    else if navigationOptionsPresented { navigationOptions }
                    if menuPresented { navigationMenu }
                }
            }
        }
        .alert("この目標へナビ開始", isPresented: $confirmNavigation) {
            Button("Go!") { if let waypoint = navigationCandidate { selected = waypoint.id; following = true } }
            Button("キャンセル", role: .cancel) { navigationCandidate = nil }
        } message: {
            if let waypoint = navigationCandidate { Text(waypoint.name + "\n" + CoordinateInput.format(waypoint.latitude, isLatitude: true) + ", " + CoordinateInput.format(waypoint.longitude, isLatitude: false)) }
        }
    }
    private var transferDashboard: some View {
        navigationDashboard
        .modifier(MapImportPresentation(gps: gps, importingWaypoints: $importingWaypoints))
    }
    private var presentedDashboard: some View {
        transferDashboard
        .sheet(isPresented: $sharing) { if let exported { ShareView(url: exported) } }
        .sheet(isPresented: $libraryPresented) { MapLibraryView(gps: gps) }
        .sheet(isPresented: $settings) { waypointEditor }
        .sheet(isPresented: $waypointListPresented) { waypointList.onAppear { waypointFolder=mainWaypointFolder } }
        .sheet(isPresented: $trackListPresented) {
            TrackListView(gps:gps,onSelect:{ file in gps.loadTrack(file);mode=1;following=false },onExport:{ file in exported=gps.export(source:file);sharing=exported != nil })
        }
        .sheet(item: $editorDraft, onDismiss: { pendingNavigationEditor = false }) { draft in
            WaypointEntryView(waypoint: draft, folders: waypointFolders, defaultFolder: mainWaypointFolder) { waypoint, navigate in
                gps.upsert(waypoint)
                if navigate || pendingNavigationEditor { proposeNavigation(waypoint) }
            }
        }
    }
    private var previewDashboard: some View {
        presentedDashboard.onChange(of: scenePhase) { _, phase in gps.preview(phase == ScenePhase.active) }
        .onAppear {
            gps.preview(true)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--preview-signal-video-a") {
                UserDefaults.standard.set("video-20", forKey: "signalFlagProfile")
                mode = 4
            }
            if ProcessInfo.processInfo.arguments.contains("--preview-signal-video-b") {
                UserDefaults.standard.set("video-13", forKey: "signalFlagProfile")
                mode = 4
            }
            #endif
            #if DEBUG
            // Isolated simulator fixture: the archive has two points, while the
            // import starts with only the existing point. No release code uses it.
            let mixedExportFixture = ProcessInfo.processInfo.arguments.contains("--preview-mixed-import-export")
            let mixedBaselineFixture = ProcessInfo.processInfo.arguments.contains("--preview-mixed-import-baseline")
            if mixedExportFixture || mixedBaselineFixture,
               let existing = UUID(uuidString: "00000000-0000-0000-0000-000000000101"),
               let new = UUID(uuidString: "00000000-0000-0000-0000-000000000102") {
                let section = "取込検証"
                var points = gps.waypoints.filter { $0.id != existing && $0.id != new }
                points.append(Waypoint(id: existing, name: "PARITY EXISTING", latitude: 0.017, longitude: 0.061, group: section))
                if mixedExportFixture {
                    points.append(Waypoint(id: new, name: "PARITY NEW", latitude: 0.018, longitude: 0.062, group: section))
                }
                var library = gps.library
                if !library.groups.contains(section) { library.groups.append(section) }
                try? gps.saveLibrary(points, library)
            }
            if ProcessInfo.processInfo.arguments.contains("--preview-library-overlays") {
                var items=gps.waypoints
                if items.count<3 { items.append(Waypoint(name:"TEST C",latitude:0.016,longitude:0.068)) }
                if items.count>=3 {
                    if ProcessInfo.processInfo.arguments.contains("--preview-group-export"),
                       let first = items.firstIndex(where: { $0.name == "TEST A" }) {
                        items[first].group = "デモ海域"
                    }
                    var circle=MapFeature(name:"半径200m",kind:"circle");circle.waypointIDs=[items[0].id];circle.group="デモ海域"
                    var area=MapFeature(name:"囲みエリア",kind:"area");area.waypointIDs=Array(items.prefix(3)).map(\.id);area.color="#CC44AA";area.group="デモ海域"
                    var line=MapFeature(name:"地点間の直線",kind:"line");line.waypointIDs=Array(items.prefix(2)).map(\.id);line.color="#FFFF00";line.group="デモ海域"
                    try? gps.saveLibrary(items,MapLibrary(groups:["デモ海域"],features:[circle,area,line]))
                }
            }
            if ProcessInfo.processInfo.arguments.contains("--preview-library") || ProcessInfo.processInfo.arguments.contains("--preview-circle-editor") { libraryPresented=true }
            if ProcessInfo.processInfo.arguments.contains("--preview-map-operations") { mapOperationsCoordinate = .init(latitude: 0.018, longitude: 0.067); mapOperationsPresented = true }
            if ProcessInfo.processInfo.arguments.contains("--preview-navigation-options") { navigationOptionsPresented = true }
            if ProcessInfo.processInfo.arguments.contains("--preview-focus") { mode=2 }
            if ProcessInfo.processInfo.arguments.contains("--preview-settings") { settings=true }
            if ProcessInfo.processInfo.arguments.contains("--preview-menu") { menuPresented = true }
            if ProcessInfo.processInfo.arguments.contains("--preview-mode-picker") {
                modeSelectorPresented = true
                menuPresented = true
            }
            if ProcessInfo.processInfo.arguments.contains("--preview-wind-mark-log") || ProcessInfo.processInfo.arguments.contains("--preview-wind-tab") { mode = 5 }
            if ProcessInfo.processInfo.arguments.contains("--preview-waypoint-list") { waypointListPresented = true }
            if ProcessInfo.processInfo.arguments.contains("--preview-track-list") { trackListPresented = true }
            if ProcessInfo.processInfo.arguments.contains("--preview-waypoint") {
                gps.library.groups=Array(Set(gps.library.groups+["港一覧","デモ海域"])).sorted()
                savedMainWaypointFolder="港一覧"
                editorDraft = Waypoint(name: "新規ウェイポイント", latitude: 0.019528, longitude: 0.027130, colorName: "#12ABCD", markSymbol: "marine.harbor", group:"港一覧")
            }
            #endif
            selected = savedTarget == "__none__" ? nil : (gps.waypoints.first { $0.id.uuidString == savedTarget }?.id ?? gps.waypoints.first?.id)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--target-none") { selected = nil; savedTarget = "__none__" }
            #endif
            WatchNavigationBridge.shared.setWaypoints(gps.waypoints)
            WatchNavigationBridge.shared.setTarget(target, metric: metricUnits)
        }
    }
    var body: some View {
        previewDashboard.onChange(of: gps.quickWaypointID) { _, value in
            if let value { selected = value; following = true }
        }
        .alert("アップデートがあります", isPresented: $showUpdateNotice) {
            Button("TestFlightを開く") { if let url = URL(string: "itms-beta://") { UIApplication.shared.open(url) } }
            Button("あとで", role: .cancel) {}
        } message: { Text(updateNoticeMessage) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { checkForAppUpdate() } }
        .onAppear { UIApplication.shared.isIdleTimerDisabled=keepScreenAwake; checkForAppUpdate() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled=false }
        .onChange(of:keepScreenAwake) { _, value in UIApplication.shared.isIdleTimerDisabled=value }
        .onChange(of: selected) { _, value in
            savedTarget = value?.uuidString ?? "__none__"
            WatchNavigationBridge.shared.setTarget(target, metric: metricUnits)
        }
        .onChange(of: metricUnits) { _, _ in WatchNavigationBridge.shared.setTarget(target, metric: metricUnits) }
        .onReceive(gps.$waypoints) { points in
            WatchNavigationBridge.shared.setWaypoints(points)
        }
        .onReceive(NotificationCenter.default.publisher(for: .watchTargetChanged)) { notification in
            guard let id = notification.userInfo?["targetID"] as? String else { return }
            selected = gps.waypoints.first { $0.id.uuidString == id }?.id
            savedTarget = selected?.uuidString ?? "__none__"
        }
        .onReceive(NotificationCenter.default.publisher(for: .watchStartLineWaypointRequested)) { notification in
            guard let kind = notification.userInfo?["kind"] as? String,
                  let latitude = notification.userInfo?["latitude"] as? Double,
                  let longitude = notification.userInfo?["longitude"] as? Double else { return }
            gps.upsertStartLineWaypoint(kind: kind, coordinate: StartLineCoordinate(latitude: latitude, longitude: longitude))
        }
        .onChange(of: gps.waypoints.count) { _, _ in
            if let selected, !gps.waypoints.contains(where: { $0.id == selected }) { self.selected = nil }
        }
        .alert("位置情報を常に許可", isPresented: $gps.showAlwaysLocationSettingsAlert) {
            Button("設定を開く") {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            Button("あとで", role: .cancel) {}
        } message: {
            Text("画面を消した後も航跡記録を続けるには、位置情報の許可を「常に」に変更してください。")
        }
    }

    private func checkForAppUpdate() {
        #if DEBUG && targetEnvironment(simulator)
        // Native parity tests run against a fixed app build, not the public release feed.
        if ProcessInfo.processInfo.environment["SAILING_PARITY_ISOLATE_RELEASE_FEED"] == "1" { return }
        #endif
        guard updateNoticeCheckedVersion.isEmpty else { return }
        guard let url = URL(string: "https://api.github.com/repos/GoldenFalcons18/gps-pwa/releases?per_page=100") else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data,
                  let releases = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  let release = releases.first(where: { (($0["tag_name"] as? String) ?? "").hasPrefix("android-v") }),
                  let tag = release["tag_name"] as? String,
                  let body = release["body"] as? String else { return }
            let latestVersion = String(tag.dropFirst("android-v".count))
            guard let marker = body.range(of: "iPhone／Watch build "),
                  let latestBuild = Int(body[marker.upperBound...].prefix(while: \.isNumber)) else { return }
            let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
            let currentBuild = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
            guard latestVersion.compare(currentVersion, options: .numeric) == .orderedDescending || (latestVersion == currentVersion && latestBuild > currentBuild) else { return }
            DispatchQueue.main.async {
                let key = "\(latestVersion)-\(latestBuild)"
                guard updateNoticeCheckedVersion != key else { return }
                updateNoticeCheckedVersion = key
                updateNoticeMessage = "最新バージョン：\(latestVersion)（ビルド \(latestBuild)）\nTestFlightを開いて更新してください。"
                showUpdateNotice = true
            }
        }.resume()
    }


}
struct ShareView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
@main struct SailingGPSApp: App { var body: some Scene { WindowGroup { ContentView() } } }



private struct NumericCompassTape: View {
    let heading: Double?
    let label: String
    @State private var tapeHeading: Double = 0

    var body: some View {
        GeometryReader { proxy in
            let displayedHeading = ((tapeHeading.truncatingRemainder(dividingBy: 360) + 360)
                .truncatingRemainder(dividingBy: 360))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(label == "磁気コンパス利用不可" ? .red : .gray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text(heading == nil ? "---" : String(format: "%.0f°", displayedHeading))
                        .font(.system(size: 39, weight: .medium, design: .monospaced))
                        .minimumScaleFactor(0.55)
                        .lineLimit(1)
                }
                .frame(width: proxy.size.width * 0.36, alignment: .leading)

                Rectangle()
                    .fill(.orange)
                    .frame(width: 1)

                GeometryReader { scale in
                    let width = scale.size.width
                    let height = scale.size.height
                    let center = width / 2
                    let degreesVisible: CGFloat = 48
                    let pointsPerDegree = width / degreesVisible
                    let wholeHeading = floor(tapeHeading)
                    let fraction = CGFloat(tapeHeading - wholeHeading)
                    let baseDegree = Int(wholeHeading)
                    let baseline = height * 0.76

                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(Color.gray.opacity(0.75), lineWidth: 1)

                        Path { path in
                            path.move(to: CGPoint(x: 5, y: baseline))
                            path.addLine(to: CGPoint(x: width - 5, y: baseline))
                        }
                        .stroke(Color.gray.opacity(0.8), lineWidth: 1)

                        ForEach(-24...24, id: \.self) { step in
                            let rawDegree = baseDegree + step
                            let degree = (rawDegree % 360 + 360) % 360
                            let x = center + CGFloat(step) * pointsPerDegree - fraction * pointsPerDegree
                            let major = degree.isMultiple(of: 30)
                            let medium = degree.isMultiple(of: 10)
                            let tickHeight = major ? height * 0.31 : (medium ? height * 0.21 : height * 0.11)

                            Path { path in
                                path.move(to: CGPoint(x: x, y: baseline - tickHeight))
                                path.addLine(to: CGPoint(x: x, y: baseline))
                            }
                            .stroke(Color.white.opacity(major ? 0.95 : (medium ? 0.72 : 0.43)),
                                    style: StrokeStyle(lineWidth: major ? 1.6 : 1, lineCap: .round))

                            if medium {
                                Text(String(format: "%03d°", degree))
                                    .font(.system(size: major ? 9 : 7.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(.white.opacity(major ? 0.95 : 0.82))
                                    .position(x: x, y: height * 0.90)
                            }
                        }

                        Path { path in
                            path.move(to: CGPoint(x: center, y: 4))
                            path.addLine(to: CGPoint(x: center - 5, y: 14))
                            path.addLine(to: CGPoint(x: center + 5, y: 14))
                            path.closeSubpath()
                        }
                        .fill(.orange)

                        Path { path in
                            path.move(to: CGPoint(x: center, y: 14))
                            path.addLine(to: CGPoint(x: center, y: baseline))
                        }
                        .stroke(.orange, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    }
                    .clipped()
                    .accessibilityLabel("コンパステープ")
                }
            }
            .padding(.horizontal, 7)
            .overlay(alignment: .top) {
                Rectangle().fill(.gray).frame(height: 1)
            }
        }
        .onAppear {
            if let heading { tapeHeading = heading }
        }
        .onChange(of: heading) { _, newHeading in
            guard let newHeading, newHeading.isFinite else { return }
            let normalizedCurrent = ((tapeHeading.truncatingRemainder(dividingBy: 360)) + 360)
                .truncatingRemainder(dividingBy: 360)
            let delta = ((newHeading - normalizedCurrent + 540).truncatingRemainder(dividingBy: 360)) - 180
            withAnimation(.linear(duration: 0.24)) {
                tapeHeading += delta
            }
        }
    }

}
