import SwiftUI
import MapKit

/// A persistent overlay whose points can change without removing the overlay from MapKit.
/// Replacing MKPolyline on every GPS/compass sample briefly clears the old line and
/// causes a visible blink while MapKit builds a new renderer.
private final class LiveLineOverlay: NSObject, MKOverlay {
    private(set) var points: [CLLocationCoordinate2D] = []
    var strokeColor: UIColor = .systemGray
    private var lastCoordinate = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    private var lastBoundingMapRect: MKMapRect?
    var coordinate: CLLocationCoordinate2D {
        lastCoordinate
    }
    var boundingMapRect: MKMapRect {
        lastBoundingMapRect ?? MKMapRect(origin: MKMapPoint(coordinate), size: MKMapSize(width: 1, height: 1))
    }

    func update(_ newPoints: [CLLocationCoordinate2D]) {
        points = newPoints
        guard !newPoints.isEmpty else { return }
        lastCoordinate = CLLocationCoordinate2D(
            latitude: newPoints.reduce(0) { $0 + $1.latitude } / Double(newPoints.count),
            longitude: newPoints.reduce(0) { $0 + $1.longitude } / Double(newPoints.count)
        )
        let mapPoints = newPoints.map { MKMapPoint($0) }
        let minX = mapPoints.map(\.x).min() ?? 0
        let maxX = mapPoints.map(\.x).max() ?? minX
        let minY = mapPoints.map(\.y).min() ?? 0
        let maxY = mapPoints.map(\.y).max() ?? minY
        let newRect = MKMapRect(x: minX, y: minY, width: max(maxX - minX, 1), height: max(maxY - minY, 1))
        lastBoundingMapRect = lastBoundingMapRect.map { $0.union(newRect) } ?? newRect
    }
}

private final class LiveLineRenderer: MKOverlayRenderer {
    private let line: LiveLineOverlay
    private let width: CGFloat

    init(overlay: LiveLineOverlay, width: CGFloat) {
        self.line = overlay
        self.width = width
        super.init(overlay: overlay)
    }

    override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        guard line.points.count > 1 else { return }
        context.setStrokeColor(line.strokeColor.cgColor)
        context.setLineWidth(width / zoomScale)
        context.setLineJoin(.round)
        context.setLineCap(.round)
        context.beginPath()
        for (index, coordinate) in line.points.enumerated() {
            let point = self.point(for: MKMapPoint(coordinate))
            if index == 0 { context.move(to: point) } else { context.addLine(to: point) }
        }
        context.strokePath()
    }
}

/// Map projection and course marks are display-only; they never enter the recorded track.
struct AppleNavigationMapView: UIViewRepresentable {
    let location: CLLocation?
    let heading: Double?
    let waypoints: [Waypoint]
    let library: MapLibrary
    let showWaypoints: Bool
    let showCourse: Bool
    let courseLineLengthMeters: Int
    let courseMarkIntervalMeters: Int
    let track: [CLLocationCoordinate2D]
    let isRecording: Bool
    @Binding var selected: UUID?
    @Binding var following: Bool
    let metersPerCm: Double
    let onMetersPerCmChanged: (Double) -> Void
    let editWaypoint: (Waypoint) -> Void
    let createWaypoint: (CLLocationCoordinate2D) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.isPitchEnabled = false
        map.showsCompass = true
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.longPress(_:)))
        map.addGestureRecognizer(press)
        map.setRegion(MKCoordinateRegion(center: .init(latitude: 35.30, longitude: 139.48), latitudinalMeters: 3000, longitudinalMeters: 3000), animated: false)
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        // Defer until MapKit has a laid-out view so the physical scale can be measured.
        DispatchQueue.main.async { coordinator.render(map) }
    }

    static func dismantleUIView(_ map: MKMapView, coordinator: Coordinator) {
        coordinator.stopAnimation()
        map.delegate = nil
    }

    final class Pin: MKPointAnnotation {
        var id: UUID?
        var kind = "waypoint"
        var colorName: String?
        var markSymbol: String?
        var markText: String?
    }
    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: AppleNavigationMapView
        private var didInitialWaypointFit = false
        private var rendering = false
        private var signature = ""
        private var courseHeading: Double?
        private var lastLocationTime: Date?
        private var lastTrackCount = -1
        private var lastTrackRecording: Bool?
        private weak var map: MKMapView?
        private let courseOverlay = LiveLineOverlay()
        private let trackOverlay = LiveLineOverlay()
        private let targetOverlay = LiveLineOverlay()
        private var displayLink: CADisplayLink?
        private var shownHeading: Double?
        private var frameTime: CFTimeInterval = 0
        private var scaleSignature = ""
        private var wasFollowing = false
        private var previousScale: Double?
        private var userScaleChangePending = false
        func stopAnimation() {
            displayLink?.invalidate(); displayLink = nil; frameTime = 0
        }
        private func startAnimation() {
            guard displayLink == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(animateHeading(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        @objc private func animateHeading(_ link: CADisplayLink) {
            guard parent.following, let map, let target = parent.heading else { stopAnimation(); return }
            let previous = shownHeading ?? target
            let unwrapped = CoordinateInput.unwrapHeading(from: previous, to: target)
            let dt = frameTime == 0 ? 1.0 / 30 : min(0.05, link.timestamp - frameTime)
            frameTime = link.timestamp
            shownHeading = previous + (unwrapped - previous) * (1 - exp(-dt / 0.12))
            applyCamera(map)
            if abs(unwrapped - previous) < 0.05 { stopAnimation() }
        }
        private func applyCamera(_ map: MKMapView) {
            guard parent.following, let point = parent.location, map.bounds.width > 0, map.bounds.height > 0 else { return }
            let camera = map.camera.copy() as! MKMapCamera
            camera.heading = CoordinateInput.normalizeHeading(shownHeading ?? parent.heading ?? 0)
            let pointsPerCm = (UIDevice.current.userInterfaceIdiom == .pad ? 132.0 : 163.0) / 2.54
            let center = CoordinateInput.followCenter(latitude: point.coordinate.latitude, longitude: point.coordinate.longitude, heading: camera.heading, mapHeight: map.bounds.height, pointsPerCm: pointsPerCm, metersPerCm: parent.metersPerCm)
            camera.centerCoordinate = .init(latitude: center.latitude, longitude: center.longitude)
            camera.pitch = 0
            map.setCamera(camera, animated: false)
            // Recalibrate scale for layout/location changes, not for every compass sample.
            let key = "\(map.bounds.size)|\((point.coordinate.latitude * 100).rounded())|\(parent.metersPerCm)"
            if key != scaleSignature {
                scaleSignature = key
                let desiredMetersPerPoint = parent.metersPerCm / pointsPerCm
                let mid = CGPoint(x: map.bounds.midX, y: map.bounds.midY)
                let a = map.convert(CGPoint(x: mid.x - 25, y: mid.y), toCoordinateFrom: map)
                let b = map.convert(CGPoint(x: mid.x + 25, y: mid.y), toCoordinateFrom: map)
                let measured = CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / 50
                if measured.isFinite && measured > 0 {
                    camera.altitude = max(1, camera.altitude * desiredMetersPerPoint / measured)
                    map.setCamera(camera, animated: false)
                }
            }
            updateBoatRotation(map)
        }
        private func updateBoatRotation(_ map: MKMapView) {
            for pin in map.annotations.compactMap({ $0 as? Pin }) where pin.kind == "boat" {
                map.view(for: pin)?.transform = CGAffineTransform(rotationAngle: ((parent.heading ?? 0) - map.camera.heading) * .pi / 180)
            }
        }
        private func updateCourse(_ map: MKMapView) {
            let existingDots = map.annotations.compactMap { $0 as? Pin }.filter { $0.kind == "course" }
            courseHeading = parent.heading
            guard parent.showCourse, let location = parent.location, let heading = parent.heading else {
                courseOverlay.update([])
                map.renderer(for: courseOverlay)?.setNeedsDisplay()
                map.removeAnnotations(existingDots)
                return
            }
            let length = min(max(parent.courseLineLengthMeters, 100), 5000)
            let interval = min(max(parent.courseMarkIntervalMeters, 25), length)
            let distances = Array(stride(from: interval, through: length, by: interval))
            var coordinates = [location.coordinate]
            for distance in distances {
                let q = CoordinateInput.destination(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, bearing: heading, meters: Double(distance))
                let coordinate = CLLocationCoordinate2D(latitude: q.latitude, longitude: q.longitude)
                coordinates.append(coordinate)
                let title = "\(distance) m"
                if let dot = existingDots.first(where: { $0.title == title }) { dot.coordinate = coordinate }
                else { let dot = Pin(); dot.kind = "course"; dot.title = title; dot.coordinate = coordinate; map.addAnnotation(dot) }
            }
            if distances.last != length {
                let q = CoordinateInput.destination(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude, bearing: heading, meters: Double(length))
                coordinates.append(CLLocationCoordinate2D(latitude: q.latitude, longitude: q.longitude))
            }
            let validTitles = Set(distances.map { "\($0) m" })
            map.removeAnnotations(existingDots.filter { !validTitles.contains($0.title ?? "") })
            courseOverlay.update(coordinates)
            map.renderer(for: courseOverlay)?.setNeedsDisplay()
        }
        init(_ parent: AppleNavigationMapView) { self.parent = parent }

        @objc func longPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let map = gesture.view as? MKMapView else { return }
            parent.following = false
            let point = gesture.location(in: map)
            let hit = map.annotations.compactMap { $0 as? Pin }.filter { parent.showWaypoints && $0.kind == "waypoint" }.first { pin in
                guard let view = map.view(for: pin) else { return false }
                return view.bounds.insetBy(dx: -8, dy: -8).contains(view.convert(point, from: map))
            }
            if let id = hit?.id, let waypoint = parent.waypoints.first(where: { $0.id == id }) { parent.editWaypoint(waypoint) }
            else { parent.createWaypoint(map.convert(point, toCoordinateFrom: map)) }
        }
        func render(_ map: MKMapView) {
            guard !rendering else { return }
            rendering = true
            defer { rendering = false }
            self.map = map
            let p = parent
            if let previousScale, previousScale != p.metersPerCm, !p.following {
                let camera = map.camera.copy() as! MKMapCamera
                camera.altitude *= p.metersPerCm / previousScale
                map.setCamera(camera, animated: false)
            }
            previousScale = p.metersPerCm
            if p.following != wasFollowing { scaleSignature = ""; wasFollowing = p.following }
            let librarySignature = (try? JSONEncoder().encode(p.library)).map { String(decoding:$0,as:UTF8.self) } ?? ""
            let key = "\(librarySignature)|\(p.waypoints.map{$0.group ?? ""}.joined())|\(p.selected?.uuidString ?? "")|\(p.waypoints.map { "\($0.id)|\($0.name)|\($0.latitude)|\($0.longitude)|\($0.colorName ?? "orange")|\($0.markSymbol ?? "flag.fill")|\($0.markText ?? "")" }.joined())|\(p.showWaypoints)|\(p.showCourse)|\(p.courseLineLengthMeters)|\(p.courseMarkIntervalMeters)"
            let staticChanged = key != signature
            if staticChanged {
                signature = key
                courseHeading = nil
                let visibleWaypoints = p.showWaypoints ? p.waypoints.filter { !p.library.hiddenGroups.contains($0.group ?? "") } : []
                let existingPins = map.annotations.compactMap { $0 as? Pin }.filter { $0.kind == "waypoint" }
                let visibleIDs = Set(visibleWaypoints.map(\.id))
                map.removeAnnotations(existingPins.filter { $0.id.map { !visibleIDs.contains($0) } ?? true })
                for wp in visibleWaypoints {
                    if let pin = existingPins.first(where: { $0.id == wp.id }) {
                        let appearanceChanged = pin.title != wp.name || pin.colorName != wp.colorName || pin.markSymbol != wp.markSymbol || pin.markText != wp.markText
                        pin.title = wp.name
                        pin.coordinate = wp.coordinate
                        pin.colorName = wp.colorName
                        pin.markSymbol = wp.markSymbol
                        pin.markText = wp.markText
                        if appearanceChanged, let view = map.view(for: pin) {
                            view.image = CompactWaypointMarker.image(name: wp.name, color: UIColor(waypointColor(wp.colorName)), markText: wp.markText, markSymbol: wp.markSymbol)
                            view.centerOffset = CGPoint(x: 0, y: -(view.image?.size.height ?? 38) / 2)
                            view.accessibilityLabel = wp.name
                        }
                    } else {
                        let pin = Pin(); pin.id = wp.id; pin.title = wp.name; pin.coordinate = wp.coordinate; pin.colorName = wp.colorName; pin.markSymbol = wp.markSymbol; pin.markText = wp.markText
                        map.addAnnotation(pin)
                    }
                }
                map.removeOverlays(map.overlays.filter { (($0 as? MKPolyline)?.title ?? ($0 as? MKPolygon)?.title ?? "").hasPrefix("feature:") })
                for f in p.library.visibleGeometry(p.waypoints.map(\.archiveEntry)) {
                    let points = f.points.map{CLLocationCoordinate2D(latitude:$0.latitude,longitude:$0.longitude)}
                    if f.kind == "line" { let line=MKPolyline(coordinates:points,count:points.count);line.title="feature:"+f.color;map.addOverlay(line) }
                    else { let area=MKPolygon(coordinates:points,count:points.count);area.title="feature:"+f.color;map.addOverlay(area) }
                }
            }
            // Keep the live lines above saved map features, matching their former order.
            for overlay in [trackOverlay, targetOverlay, courseOverlay] where !map.overlays.contains(where: { $0 === overlay }) {
                map.addOverlay(overlay)
            }
            let locationChanged = lastLocationTime != p.location?.timestamp
            let trackColor = p.isRecording ? UIColor.systemOrange : UIColor.systemGray
            trackOverlay.strokeColor = trackColor
            if locationChanged || lastTrackCount != p.track.count || lastTrackRecording != p.isRecording {
                lastLocationTime = p.location?.timestamp
                lastTrackCount = p.track.count
                lastTrackRecording = p.isRecording
                trackOverlay.update(p.track)
                map.renderer(for: trackOverlay)?.setNeedsDisplay()
            }
            if let location = p.location {
                if let pin = map.annotations.compactMap({ $0 as? Pin }).first(where: { $0.kind == "boat" }) { pin.coordinate = location.coordinate }
                else { let pin = Pin(); pin.kind = "boat"; pin.title = "現在地"; pin.coordinate = location.coordinate; map.addAnnotation(pin) }
            }
            if locationChanged || staticChanged {
                if let location = p.location, let target = p.waypoints.first(where: { $0.id == p.selected }) {
                    targetOverlay.update([location.coordinate, target.coordinate])
                } else { targetOverlay.update([]) }
                map.renderer(for: targetOverlay)?.setNeedsDisplay()
            }
            if staticChanged || locationChanged || courseHeading != p.heading || (p.showCourse && !map.overlays.contains(where: { ($0 as? MKPolyline)?.title == "course" })) {
                updateCourse(map)
            }
            updateBoatRotation(map)
            if !didInitialWaypointFit && p.showWaypoints && !p.waypoints.isEmpty {
                let pins = map.annotations.compactMap { $0 as? Pin }.filter { $0.kind != "course" }
                if !pins.isEmpty {
                    didInitialWaypointFit = true
                    map.showAnnotations(pins, animated: false)
                }
            }
            if p.following {
                if shownHeading == nil { shownHeading = p.heading }
                applyCamera(map)
                if p.heading != nil { startAnimation() }
            } else { stopAnimation() }
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            var interacting = false
            for child in mapView.subviews {
                for gesture in child.gestureRecognizers ?? [] {
                    if gesture.state == UIGestureRecognizer.State.began || gesture.state == UIGestureRecognizer.State.changed { interacting = true }
                }
            }
            if interacting {
                userScaleChangePending = true
                if parent.following { DispatchQueue.main.async { self.parent.following = false } }
            }
        }
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            guard userScaleChangePending else { return }
            userScaleChangePending = false
            let pointsPerCm = (UIDevice.current.userInterfaceIdiom == .pad ? 132.0 : 163.0) / 2.54
            let left = mapView.convert(CGPoint(x: 0, y: mapView.bounds.midY), toCoordinateFrom: mapView)
            let right = mapView.convert(CGPoint(x: mapView.bounds.maxX, y: mapView.bounds.midY), toCoordinateFrom: mapView)
            let physicalWidthCm = mapView.bounds.width / pointsPerCm
            guard physicalWidthCm > 0 else { return }
            let scale = CLLocation(latitude: left.latitude, longitude: left.longitude)
                .distance(from: CLLocation(latitude: right.latitude, longitude: right.longitude)) / physicalWidthCm
            guard scale.isFinite, scale > 0, abs(scale - parent.metersPerCm) / parent.metersPerCm > 0.02 else { return }
            previousScale = min(max(scale, 12.5), 6400)
            DispatchQueue.main.async { self.parent.onMetersPerCmChanged(min(max(scale, 12.5), 6400)) }
        }
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let line = overlay as? LiveLineOverlay {
                if line === courseOverlay { return LiveLineRenderer(overlay: line, width: 2) }
                if line === targetOverlay { return LiveLineRenderer(overlay: line, width: 3) }
                line.strokeColor = parent.isRecording ? .systemOrange : .systemGray
                return LiveLineRenderer(overlay: line, width: 3)
            }
            if let area = overlay as? MKPolygon {
                let renderer=MKPolygonRenderer(polygon:area);let color=UIColor(waypointColor(area.title?.replacingOccurrences(of:"feature:",with:"") ?? "#00AAFF"));renderer.strokeColor=color;renderer.fillColor=color.withAlphaComponent(0.25);renderer.lineWidth=3;return renderer
            }
            if let line = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = line.title?.hasPrefix("feature:")==true ? UIColor(waypointColor(String(line.title!.dropFirst(8)))) : line.title == "target" ? .green : line.title == "course" ? .black : .orange
                renderer.lineWidth = line.title == "course" ? 2 : 3
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let pin = annotation as? Pin else { return nil }
            if pin.kind == "boat" {
                let view = MKAnnotationView(annotation: pin, reuseIdentifier: nil)
                view.image = UIImage(systemName: "location.north.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .bold))?.withTintColor(.systemRed, renderingMode: .alwaysOriginal)
                view.transform = CGAffineTransform(rotationAngle: ((parent.heading ?? 0) - mapView.camera.heading) * .pi / 180)
                view.displayPriority = .required; view.canShowCallout = true
                return view
            }
            if pin.kind == "course" {
                let view = MKAnnotationView(annotation: pin, reuseIdentifier: nil)
                view.frame = CGRect(x: 0, y: 0, width: 8, height: 8)
                view.backgroundColor = .black; view.layer.cornerRadius = 4; view.canShowCallout = true
                view.layer.borderColor = UIColor.white.cgColor; view.layer.borderWidth = 1
                view.displayPriority = .required; view.collisionMode = .circle
                return view
            }
            let view = MKAnnotationView(annotation:pin,reuseIdentifier:nil)
            view.image=CompactWaypointMarker.image(name:pin.title ?? "",color:UIColor(waypointColor(pin.colorName)),markText:pin.markText,markSymbol:pin.markSymbol)
            view.centerOffset=CGPoint(x:0,y:-(view.image?.size.height ?? 38)/2)
            view.displayPriority = .required;view.collisionMode = .rectangle
            view.canShowCallout=false;view.isEnabled=false
            view.accessibilityLabel=pin.title
            return view
        }
        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if (view.annotation as? Pin)?.kind == "waypoint" { mapView.deselectAnnotation(view.annotation, animated: false) }
        }
    }
}


/// A fixed-size image prevents MapKit from resetting native marker transforms.
/// Every point keeps its name; selected and ordinary points share the same dimensions.
enum CompactWaypointMarker {
    static func image(name:String,color:UIColor,markText:String?,markSymbol:String?)->UIImage {
        let font=UIFont.systemFont(ofSize:9,weight:.medium)
        let attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:UIColor.white,.strokeColor:UIColor.black.withAlphaComponent(0.85),.strokeWidth:-2]
        let normalized = name.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let allLines = normalized.components(separatedBy: "\n")
        var lines = Array(allLines.prefix(8))
        if allLines.count > 8 { lines[7] += "…" }
        let sizes = lines.map { ($0 as NSString).size(withAttributes: attrs) }
        let lineHeight = ceil(font.lineHeight)
        let extra = CGFloat(max(0, lines.count - 1)) * lineHeight
        let width = ceil(max(22, (sizes.map(\.width).max() ?? 0) + 8))
        let height: CGFloat = 38 + extra
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { _ in
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: (width - sizes[index].width) / 2, y: CGFloat(index) * lineHeight), withAttributes: attrs)
            }
            let x=width/2
            color.setFill()
            let tail=UIBezierPath();tail.move(to:CGPoint(x:x-6,y:27+extra));tail.addLine(to:CGPoint(x:x,y:height));tail.addLine(to:CGPoint(x:x+6,y:27+extra));tail.close();tail.fill()
            UIBezierPath(ovalIn:CGRect(x:x-9,y:14+extra,width:18,height:18)).fill()
            if let text=markText,!text.isEmpty {
                let glyph:[NSAttributedString.Key:Any]=[.font:UIFont.systemFont(ofSize:10,weight:.semibold),.foregroundColor:UIColor.white]
                let size=(text as NSString).size(withAttributes:glyph)
                (text as NSString).draw(at:CGPoint(x:x-size.width/2,y:23+extra-size.height/2),withAttributes:glyph)
            } else {
                MarineMarks.image(markSymbol ?? "flag.fill").withTintColor(.white,renderingMode:.alwaysOriginal).draw(in:CGRect(x:x-5,y:18+extra,width:10,height:10))
            }
        }
    }
}
