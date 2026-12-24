import SwiftUI
import MapKit
import UniformTypeIdentifiers

struct MapLibraryView: View {
    @ObservedObject var gps: GPSRecorder
    @State private var importing = false
    @State private var sharedFile: MapShareFile?
    @Environment(\.dismiss) private var dismiss
    @State private var selected: [UUID] = []
    @State private var groupName = ""
    @State private var destinationGroup = ""
    @State private var scope = "all"
    @State private var choosingExportScope = false
    @State private var choosingExportGroup = false
    @State private var exportGroup = MapExportSelection.mainFolder
    @State private var featureDraft: MapFeature?
    @State private var error = ""
    @State private var showingError = false
    @State private var renameGroup: String?
    @State private var renamedGroup = ""
    @State private var confirmGroup: String?
    @State private var confirmFeature: MapFeature?
    @State private var renamePresented = false
    @State private var featureDeletePresented = false
    private var exportFolders: [String] {
        ([MapExportSelection.mainFolder] + groups.map { MapExportSelection.folderName($0) })
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }
    private var groups: [String] { Array(Set(gps.library.groups + gps.waypoints.compactMap(\.group) + gps.library.features.map(\.group))).filter{!$0.isEmpty}.sorted() }
    private func commit(_ items:[Waypoint],_ library:MapLibrary) {
        do { try gps.saveLibrary(items,library) } catch { self.error=error.localizedDescription;showingError=true }
    }
    private var groupDeletionPresented: Binding<Bool> {
        Binding(get: { confirmGroup != nil }, set: { if !$0 { confirmGroup = nil } })
    }
    private func deleteGroup(_ group: String) {
        var library = gps.library
        library.groups = groups.filter { $0 != group }
        library.hiddenGroups.removeAll { $0 == group }
        library.features = library.features.map { feature in
            var feature = feature
            if feature.group == group { feature.group = "" }
            return feature
        }
        commit(gps.waypoints.map { waypoint in
            var waypoint = waypoint
            if waypoint.group == group { waypoint.group = MapExportSelection.mainFolder }
            return waypoint
        }, library)
    }
    var body: some View {
        NavigationStack {
            List {
                Section("インポート") {
                    Button("KMZ / KML / JSONを取り込む") { importing = true }
                        .accessibilityIdentifier("map-library-import")
                    Text("コンパス55のKMZを選べます。既存の地点は残して追加し、同じ内容の地点は重複を省きます。").font(.caption)
                }
                Section("エクスポート") {
                    Button {
                        choosingExportGroup = false
                        choosingExportScope = true
                    } label: {
                        HStack {
                            Text("対象").foregroundStyle(.primary)
                            Spacer()
                            Text(exportScopeLabel).foregroundStyle(.secondary)
                            Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }
                    .accessibilityLabel("対象")
                    .accessibilityValue(exportScopeLabel)
                    .accessibilityIdentifier("map-export-scope")
                    HStack { Button("KMZ"){output("kmz")};Spacer();Button("KML"){output("kml")};Spacer();Button("JSON・地点のみ"){output("json")} }
                }
                Section("グループ") {
                    HStack { TextField("新しいグループ名",text:$groupName);Button("追加") { let g=groupName.trimmingCharacters(in:.whitespacesAndNewlines);guard !g.isEmpty else{return};var l=gps.library;l.groups=Array(Set(groups+[g])).sorted();commit(gps.waypoints,l);groupName="" } }
                    ForEach(groups,id:\.self){g in
                        HStack {
                            Toggle(isOn:Binding(get:{!gps.library.hiddenGroups.contains(g)},set:{shown in var l=gps.library;l.hiddenGroups.removeAll{$0==g};if !shown{l.hiddenGroups.append(g)};commit(gps.waypoints,l)})) { Text("\(g) (\(gps.waypoints.filter{($0.group ?? "")==g}.count))") }
                            Menu { Button("名前を変更"){renameGroup=g;renamedGroup=g;renamePresented=true};Button("削除・地点はメインフォルダへ", role: .destructive) { confirmGroup = g } } label:{Image(systemName:"ellipsis.circle")}
                                .accessibilityLabel("\(g) の操作")
                                .accessibilityIdentifier("map-group-menu-\(g)")
                        }
                    }
                    if !groups.isEmpty {
                        Picker("選択した地点の移動先",selection:$destinationGroup){ForEach(groups,id:\.self){Text($0).tag($0)}}
                    } else {
                        Text("移動先グループがありません。先にグループを作成してください。").font(.caption).foregroundStyle(.secondary)
                    }
                    Button("選択した\(selected.count)地点を移動") {
                        guard groups.contains(destinationGroup) else { return }
                        commit(gps.waypoints.map{w in var w=w;if selected.contains(w.id){w.group=destinationGroup};return w},gps.library)
                    }.disabled(selected.isEmpty || !groups.contains(destinationGroup))
                }
                Section("エリア・直線") {
                    HStack { Button("円"){featureDraft=MapFeature(name:"円エリア",kind:"circle")};Spacer();Button("囲み"){featureDraft=MapFeature(name:"囲みエリア",kind:"area")};Spacer();Button("直線"){featureDraft=MapFeature(name:"直線",kind:"line")} }
                    ForEach(gps.library.features){f in HStack {
                        Button(f.name){featureDraft=f};Spacer()
                        Toggle("表示",isOn:Binding(get:{f.visible},set:{value in var l=gps.library;if let i=l.features.firstIndex(where:{$0.id==f.id}){l.features[i].visible=value};commit(gps.waypoints,l)})).labelsHidden()
                        Button(role:.destructive){confirmFeature=f;featureDeletePresented=true} label:{Image(systemName:"trash")}
                    } }
                }
                Section("地点を選択（出力・所属変更用）") {
                    ForEach(gps.waypoints){w in Button {
                        if selected.contains(w.id){selected.removeAll{$0==w.id}}else{selected.append(w.id)}
                    } label:{HStack{Image(systemName:selected.contains(w.id) ? "checkmark.circle.fill" : "circle");Text(w.name);Spacer();Text((w.group ?? "").isEmpty ? "メインフォルダ" : w.group!).font(.caption)}} }
                }
            }.buttonStyle(.borderless)
                .onAppear {
                    if !groups.contains(destinationGroup) { destinationGroup = groups.first ?? "" }
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--preview-circle-editor") { featureDraft=MapFeature(name:gps.waypoints.first?.name ?? "円エリア",kind:"circle",waypointIDs:gps.waypoints.first.map{[$0.id]} ?? []) }
                    #endif
                }
                .navigationTitle("地点・グループ・エリア")
                .toolbar { ToolbarItem(placement:.confirmationAction){Button("閉じる"){dismiss()}} }
                .sheet(item:$featureDraft){f in MapFeatureEditor(feature:f,waypoints:gps.waypoints,groups:groups){updated in var l=gps.library;l.features.removeAll{$0.id==updated.id};l.features.append(updated);commit(gps.waypoints,l)} }
                .alert("処理できませんでした",isPresented:$showingError){Button("OK",role:.cancel){}}message:{Text(error)}
                .alert("グループ名",isPresented:$renamePresented) {
                    TextField("名前",text:$renamedGroup)
                    Button("保存"){guard let old=renameGroup else{return};let n=renamedGroup.trimmingCharacters(in:.whitespacesAndNewlines);guard !n.isEmpty else{return};var l=gps.library;l.groups=Array(Set(groups.filter{$0 != old}+[n])).sorted();l.hiddenGroups=l.hiddenGroups.map{$0==old ? n : $0};l.features=l.features.map{f in var f=f;if f.group==old{f.group=n};return f};commit(gps.waypoints.map{w in var w=w;if w.group==old{w.group=n};return w},l);renameGroup=nil}
                    Button("キャンセル",role:.cancel){renameGroup=nil}
                }
                .onChange(of: groups) { _, names in
                    if !names.contains(destinationGroup) { destinationGroup = names.first ?? "" }
                    if !exportFolders.contains(exportGroup) { exportGroup = MapExportSelection.mainFolder }
                }
                .confirmationDialog("図形を削除しますか？",isPresented:$featureDeletePresented,titleVisibility:.visible){Button("削除",role:.destructive){var l=gps.library;l.features.removeAll{$0.id==confirmFeature?.id};commit(gps.waypoints,l);confirmFeature=nil}}
        }
        .alert("グループを削除しますか？", isPresented: groupDeletionPresented, presenting: confirmGroup) { group in
            Button("グループを削除", role: .destructive) { deleteGroup(group) }
            Button("キャンセル", role: .cancel) { confirmGroup = nil }
        } message: { _ in
            Text("地点と図形はメインフォルダへ移します。")
        }
        .modifier(MapImportPresentation(gps: gps, importingWaypoints: $importing))
        .sheet(isPresented: $choosingExportScope) { exportScopeSheet }
        .sheet(item: $sharedFile) { ShareView(url: $0.url) }
        .preferredColorScheme(.dark).tint(.orange)
    }
    private var exportScopeLabel: String {
        switch scope {
        case "group": return exportGroup
        case "selected": return "選択した地点"
        default: return "全件"
        }
    }
    private var exportScopeSheet: some View {
        NavigationStack {
            List {
                if choosingExportGroup {
                    ForEach(exportFolders, id: \.self) { folder in
                        exportChoice(folder, selected: scope == "group" && exportGroup == folder) {
                            exportGroup = folder
                            scope = "group"
                            choosingExportScope = false
                        }.accessibilityIdentifier("map-export-folder-\(folder)")
                    }
                } else {
                    exportChoice("全件", selected: scope == "all") {
                        scope = "all"
                        choosingExportScope = false
                    }
                    exportChoice("グループ", selected: scope == "group") {
                        choosingExportGroup = true
                    }.accessibilityIdentifier("map-export-option-group")
                    exportChoice("選択した地点", selected: scope == "selected") {
                        scope = "selected"
                        choosingExportScope = false
                    }
                }
            }
            .navigationTitle(choosingExportGroup ? "グループ" : "対象")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if choosingExportGroup {
                    ToolbarItem(placement: .topBarLeading) { Button("戻る") { choosingExportGroup = false } }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { choosingExportScope = false }
                        .accessibilityIdentifier("map-export-choice-cancel")
                }
            }
        }
    }
    private func exportChoice(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name)
                Spacer()
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func output(_ format:String) {
        let exportScope: MapExportSelection.Scope = scope == "group" ? .group : (scope == "selected" ? .selected : .all)
        let selection = MapExportSelection.select(gps.waypoints.map(\.archiveEntry), features: gps.library.features,
            scope: exportScope, folder: exportGroup, selected: Set(selected), pointsOnly: format == "json")
        let chosen = Set(selection.entries.map(\.id))
        guard !chosen.isEmpty || !selection.features.isEmpty else { error="出力する地点・図形を選んでください";showingError=true;return }
        do {
            let url = try gps.exportWaypoints(gps.waypoints.filter { chosen.contains($0.id) }, features: selection.features, format: format)
            sharedFile = MapShareFile(url: url)
        } catch {
            self.error = error.localizedDescription
            showingError = true
        }
    }
}

private struct MapShareFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Keep the picker and confirmation on the view that initiated the import.
struct MapImportPresentation: ViewModifier {
    let gps: GPSRecorder
    @Binding var importingWaypoints: Bool
    @State private var pendingWaypointImport = KmlArchive.Import()
    @State private var importConfirmation = false
    @State private var transferNotice = ""
    @State private var showTransferNotice = false
    @State private var importSummary = ""

    private func reportTransfer(_ text: String) {
        transferNotice = text; showTransferNotice = true
    }
    private func readWaypointImport(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
            let data = try handle.read(upToCount: KmlArchive.maxBytes + 1) ?? Data()
            let archive = try KmlArchive.decodeTransfer(data)
            let entries = archive.waypoints
            let preview = try WaypointArchive.merge(existing: gps.waypoints.map(\.archiveEntry), incoming: entries)
            pendingWaypointImport = archive
            importSummary = "追加 \(preview.added)件・重複 \(preview.skipped)件・図形 \(archive.features.count)件\n\(archive.warnings.joined(separator:"\n"))\n既存の地点と選択中の目標は保持します。"
            importConfirmation = true
        } catch { gps.log("Waypoint import rejected: " + error.localizedDescription); reportTransfer("取り込みできませんでした。\n" + error.localizedDescription) }
    }
    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $importingWaypoints, allowedContentTypes: [.json, .xml, .zip, .data, UTType(filenameExtension:"kmz") ?? .data, UTType(filenameExtension:"kml") ?? .xml], allowsMultipleSelection: false, onCompletion: readWaypointImport)
            .alert("ウェイポイントを取り込みますか？", isPresented: $importConfirmation) {
                Button("追加する") {
                    do { let counts = try gps.importWaypoints(pendingWaypointImport); reportTransfer("追加 \(counts.0)件・重複 \(counts.1)件") }
                    catch { gps.log("Waypoint import save failed: " + error.localizedDescription); reportTransfer("保存できませんでした。\n" + error.localizedDescription) }
                    pendingWaypointImport = KmlArchive.Import()
                }
                Button("キャンセル", role: .cancel) { pendingWaypointImport = KmlArchive.Import() }
            } message: { Text(importSummary) }
            .alert("ウェイポイントの入出力", isPresented: $showTransferNotice) { Button("OK", role: .cancel) {} } message: { Text(transferNotice) }
    }
}

struct MapFeatureEditor: View {
    @State var feature: MapFeature
    let waypoints: [Waypoint]
    let groups: [String]
    let save: (MapFeature)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var error = ""
    @State private var radiusUnit = "m"
    @State private var pointFolder = ""
    private var pointFolders:[String] { Array(Set(groups + waypoints.compactMap(\.group))).filter{!$0.isEmpty}.sorted() }
    private var radiusFactor: Double { radiusUnit == "km" ? 1000 : radiusUnit == "nm" ? 1852 : 1 }
    var body: some View {
        NavigationStack {
            Form {
                TextField("名前",text:$feature.name)
                if feature.kind == "circle" {
                    HStack {
                        Text("半径")
                        TextField("200", value: Binding(
                            get: { feature.radius / radiusFactor },
                            set: { feature.radius = $0 * radiusFactor }
                        ), format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("map-circle-radius")
                    }
                    Picker("半径の単位", selection: $radiusUnit) {
                        Text("m").tag("m")
                        Text("km").tag("km")
                        Text("nm").tag("nm")
                    }.pickerStyle(.segmented)
                }
                ColorPicker("色",selection:Binding(get:{waypointColor(feature.color)},set:{c in let ui=UIColor(c);var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0;ui.getRed(&r,green:&g,blue:&b,alpha:&a);feature.color=String(format:"#%02X%02X%02X",Int(r*255),Int(g*255),Int(b*255))}),supportsOpacity:false)
                Picker("グループ",selection:$feature.group){Text("メインフォルダ").tag("");ForEach(groups,id:\.self){Text($0).tag($0)}}
                Section("作成中の地図") { FeatureDraftMap(feature:feature,entries:waypoints.map(\.archiveEntry)).frame(height:240);Text("選択順に結びます。保存するまでは仮表示です。").font(.caption) }
                Section(feature.kind=="circle" ? "中心を1地点選択" : "結ぶ順に地点を選択") {
                    Picker("地点のフォルダ",selection:$pointFolder){ForEach(pointFolders,id:\.self){Text($0).tag($0)}}
                    Text("選択済み: \(feature.waypointIDs.count)地点。フォルダを切り替えても選択は残ります。").font(.caption)
                    if feature.waypointIDs.isEmpty && !feature.coordinates.isEmpty { Text("取り込み済みの座標を維持しています。地点を選ぶと結び直します。").font(.caption) }
                    ForEach(waypoints.filter{($0.group ?? "")==pointFolder}){w in Button {
                        if feature.waypointIDs.contains(w.id){feature.waypointIDs.removeAll{$0==w.id}}
                        else if feature.kind=="circle"{feature.waypointIDs=[w.id];feature.name=w.name}
                        else{feature.waypointIDs.append(w.id)}
                    }label:{HStack{Text(feature.waypointIDs.firstIndex(of:w.id).map{"\($0+1)."} ?? "○");Text(w.name)}} }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }.onAppear { let saved=UserDefaults.standard.string(forKey:"mainWaypointFolder") ?? "";pointFolder=pointFolders.contains(saved) ? saved : (waypoints.first(where:{feature.waypointIDs.contains($0.id)})?.group ?? pointFolders.first ?? "") }.navigationTitle(feature.kind=="circle" ? "円エリア" : feature.kind=="area" ? "囲みエリア" : "地点間の直線")
                .toolbar {
                    ToolbarItem(placement:.cancellationAction){Button("キャンセル"){dismiss()}}
                    ToolbarItem(placement:.confirmationAction){Button("保存"){
                        do { guard feature.kind != "circle" || feature.waypointIDs.count==1 || (feature.waypointIDs.isEmpty && feature.coordinates.count==1) else{throw WaypointArchive.ArchiveError.invalid};if feature.kind=="circle",let id=feature.waypointIDs.first,let center=waypoints.first(where:{$0.id==id}) { feature.name=center.name };try feature.validate();save(feature);dismiss() }catch{self.error="地点数・半径・名前を確認してください。囲みは3地点以上、線は2地点以上が必要です。"}
                    }}
                }
        }.preferredColorScheme(.dark).tint(.orange)
    }
}


/// Preview only: editing never modifies the saved library until Save is tapped.
struct FeatureDraftMap: UIViewRepresentable {
    let feature: MapFeature
    let entries: [WaypointArchive.Entry]
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> MKMapView { let map=MKMapView();map.delegate=context.coordinator;return map }
    func updateUIView(_ map:MKMapView,context:Context) {
        context.coordinator.color=UIColor(waypointColor(feature.color));context.coordinator.entries=entries
        map.removeOverlays(map.overlays);map.removeAnnotations(map.annotations)
        let selected=entries.filter{feature.waypointIDs.contains($0.id)}
        let visible=selected.isEmpty ? entries : selected
        for entry in visible { let a=MKPointAnnotation();a.coordinate=CLLocationCoordinate2D(latitude:entry.latitude,longitude:entry.longitude);a.title=entry.name;map.addAnnotation(a) }
        let coordinates=feature.boundary(entries).map{CLLocationCoordinate2D(latitude:$0.latitude,longitude:$0.longitude)}
        if coordinates.count>=3 && feature.kind != "line" { map.addOverlay(MKPolygon(coordinates:coordinates,count:coordinates.count)) }
        else if coordinates.count>=2 { map.addOverlay(MKPolyline(coordinates:coordinates,count:coordinates.count)) }
        let all=coordinates + visible.map{CLLocationCoordinate2D(latitude:$0.latitude,longitude:$0.longitude)}
        var rect=MKMapRect.null
        for coordinate in all { let point=MKMapPoint(coordinate);rect=rect.union(MKMapRect(x:point.x,y:point.y,width:1,height:1)) }
        if !rect.isNull {
            if rect.size.width<100 && rect.size.height<100,let first=all.first { map.setRegion(MKCoordinateRegion(center:first,latitudinalMeters:600,longitudinalMeters:600),animated:false) }
            else { map.setVisibleMapRect(rect,edgePadding:UIEdgeInsets(top:35,left:25,bottom:35,right:25),animated:false) }
        }
    }
    final class Coordinator:NSObject,MKMapViewDelegate {
        var color=UIColor.systemBlue
        var entries:[WaypointArchive.Entry]=[]
        func mapView(_ mapView:MKMapView,viewFor annotation:MKAnnotation)->MKAnnotationView? {
            if annotation is MKUserLocation { return nil }
            let entry=entries.first{$0.latitude==annotation.coordinate.latitude && $0.longitude==annotation.coordinate.longitude}
            let mark=entry?.mark ?? "symbol:flag.fill"
            let view=MKAnnotationView(annotation:annotation,reuseIdentifier:nil)
            view.image=CompactWaypointMarker.image(name:(annotation as? MKPointAnnotation)?.title ?? "",color:entry.map{UIColor(waypointColor($0.color))} ?? color,markText:mark.hasPrefix("text:") ? String(mark.dropFirst(5)) : nil,markSymbol:mark.hasPrefix("symbol:") ? String(mark.dropFirst(7)) : "flag.fill")
            view.centerOffset=CGPoint(x:0,y:-(view.image?.size.height ?? 38)/2);view.displayPriority = .required;view.canShowCallout=true;return view
        }
        func mapView(_ mapView:MKMapView,rendererFor overlay:MKOverlay)->MKOverlayRenderer {
            if let polygon=overlay as? MKPolygon { let r=MKPolygonRenderer(polygon:polygon);r.strokeColor=color;r.fillColor=color.withAlphaComponent(0.22);r.lineWidth=2;return r }
            if let line=overlay as? MKPolyline { let r=MKPolylineRenderer(polyline:line);r.strokeColor=color;r.lineWidth=3;return r }
            return MKOverlayRenderer(overlay:overlay)
        }
    }
}
