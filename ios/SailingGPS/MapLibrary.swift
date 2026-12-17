import Foundation

struct MapCoordinate: Codable, Equatable {
    var latitude: Double
    var longitude: Double
    var valid: Bool { latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude) }
}
struct MapFeature: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var kind: String
    var waypointIDs: [UUID] = []
    var coordinates: [MapCoordinate] = []
    var radius = 200.0
    var color = "#00AAFF"
    var group = ""
    var visible = true
    func points(_ entries: [WaypointArchive.Entry]) -> [MapCoordinate] {
        if waypointIDs.isEmpty { return coordinates }
        return waypointIDs.compactMap { id in entries.first { $0.id == id }.map { MapCoordinate(latitude: $0.latitude, longitude: $0.longitude) } }
    }
    func boundary(_ entries: [WaypointArchive.Entry]) -> [MapCoordinate] {
        let p = points(entries)
        guard kind == "circle", let c = p.first else { return p }
        return (0...72).map { i in
            let value = CoordinateInput.destination(latitude: c.latitude, longitude: c.longitude, bearing: Double(i)*5, meters: radius)
            return MapCoordinate(latitude: value.latitude, longitude: value.longitude)
        }
    }
    func validate() throws {
        let count = waypointIDs.isEmpty ? coordinates.count : waypointIDs.count
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.utf8.count <= 1000,
              ["circle","area","line"].contains(kind), count >= (kind == "area" ? 3 : kind == "line" ? 2 : 1), count <= 10000,
              radius.isFinite, radius > 0, radius <= 1000000, coordinates.allSatisfy(\.valid),
              color.range(of:"^#[0-9A-Fa-f]{6}$",options:.regularExpression) != nil else { throw WaypointArchive.ArchiveError.invalid }
    }
}
struct MapLibrary: Codable, Equatable {
    var groups: [String] = []
    var hiddenGroups: [String] = []
    var features: [MapFeature] = []
}

extension MapLibrary {
    struct Geometry: Equatable {
        let id: UUID
        let kind: String
        let color: String
        let points: [MapCoordinate]
    }

    func visibleGeometry(_ entries: [WaypointArchive.Entry]) -> [Geometry] {
        let hidden = Set(hiddenGroups)
        return features.compactMap { feature in
            guard feature.visible, !hidden.contains(feature.group) else { return nil }
            let points = feature.boundary(entries)
            guard points.count >= (feature.kind == "line" ? 2 : 3), points.allSatisfy(\.valid) else { return nil }
            return Geometry(id: feature.id, kind: feature.kind, color: feature.color, points: points)
        }
    }
}


enum MapExportSelection {
    static let mainFolder = "メインフォルダ"
    enum Scope { case all, group, selected }

    static func folderName(_ group: String?) -> String {
        let name = (group ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? mainFolder : name
    }

    static func select(_ entries: [WaypointArchive.Entry], features: [MapFeature],
                       scope: Scope, folder: String, selected: Set<UUID>, pointsOnly: Bool)
        -> (entries: [WaypointArchive.Entry], features: [MapFeature]) {
        let picked = entries.filter { entry in
            switch scope {
            case .all: return true
            case .group: return folderName(entry.group) == folderName(folder)
            case .selected: return selected.contains(entry.id)
            }
        }
        let knownSelected = Set(picked.map(\.id))
        let shapes = pointsOnly ? [] : features.filter { feature in
            switch scope {
            case .all: return true
            case .group: return folderName(feature.group) == folderName(folder)
            case .selected: return !feature.waypointIDs.isEmpty && Set(feature.waypointIDs).isSubset(of: knownSelected)
            }
        }
        let needed = Set(shapes.flatMap(\.waypointIDs))
        return (picked + entries.filter { needed.contains($0.id) && !knownSelected.contains($0.id) }, shapes)
    }
}


/// One rule shared by the displayed default and current-position saves.
enum DefaultWaypointFolder {
    static func resolve(requested:String?,folders:[String],waypointFolders:[String])->String {
        let populated=Array(Set(waypointFolders)).filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.sorted()
        let available=Set(folders+populated).filter{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}.sorted()
        if let requested,available.contains(requested) { return requested }
        return populated.first ?? available.first ?? "メインフォルダ"
    }
    static func destination(explicit:String?,defaultFolder:String)->String {
        guard let explicit,!explicit.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return defaultFolder }
        return explicit
    }
}
