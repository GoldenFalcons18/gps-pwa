import SwiftUI
import CoreLocation

struct WaypointEntryView: View {
    @Environment(\.dismiss) private var dismiss
    @State var waypoint: Waypoint
    @State private var format = 1
    @State private var latitudeSelected = true
    @State private var keyboardPresented = false
    let folders: [String]
    let defaultFolder: String
    private var folderOptions:[String] { let values=Array(Set(folders + [waypoint.group ?? "",defaultFolder])).filter{!$0.isEmpty}.sorted();return values.isEmpty ? ["メインフォルダ"] : values }
    let save: (Waypoint, Bool) -> Void
    private let symbols = MarineMarks.choices
    private var folderSelection:some View {
        Picker("保存フォルダ",selection:Binding(get:{DefaultWaypointFolder.destination(explicit:waypoint.group,defaultFolder:defaultFolder)},set:{waypoint.group=$0})) {
            ForEach(folderOptions,id:\.self){Text($0 + ($0==defaultFolder ? " ★デフォルト" : "")).tag($0)}
        }.labelsHidden().accessibilityIdentifier("waypointFolder")
    }
    private var selectedColor: Binding<Color> {
        Binding(get: { waypointColor(waypoint.colorName) }, set: { color in
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            if UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
                waypoint.colorName = String(format: "#%02X%02X%02X", Int((red*255).rounded()), Int((green*255).rounded()), Int((blue*255).rounded()))
            }
        })
    }
    private var coordinate: Binding<Double> {
        latitudeSelected ? $waypoint.latitude : $waypoint.longitude
    }
    private func formatted(_ value: Double, latitude: Bool) -> String {
        let suffix = latitude ? (value.sign == .minus ? "S" : "N") : (value.sign == .minus ? "W" : "E")
        let absolute = abs(value)
        if format == 0 { return String(format: "%.6f°%@", absolute, suffix) }
        if format == 1 { return CoordinateInput.format(value, isLatitude: latitude) }
        let total = Int((absolute * 360000).rounded())
        return String(format: "%d°%02d′%05.2f″%@", total / 360000, total / 6000 % 60, Double(total % 6000) / 100, suffix)
    }
    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 0) {
            Text(label).font(.headline).foregroundStyle(.orange).frame(width: 100, alignment: .leading).padding(8).frame(maxHeight: .infinity).background(Color(white: 0.18))
            content().padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color(white: 0.28))
        }.frame(minHeight: 45).background(Color(white: 0.28))
    }
    var body: some View {
        VStack(spacing: 1) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.title2) }.accessibilityLabel("キャンセル")
                Text("ウェイポイント").font(.title3.bold())
                Spacer()
                Button("完了") {
                    if waypoint.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { waypoint.name = "ウェイポイント" }
                    save(waypoint, false); dismiss()
                }.font(.headline)
            }.foregroundStyle(.orange).padding().background(Color(white: 0.09))
            ScrollView {
                VStack(spacing: 1) {
                    row("名前") { TextField("名前", text: $waypoint.name, axis: .vertical)
                            .lineLimit(1...6).submitLabel(.return).accessibilityIdentifier("waypointName") }
                    row("注記") { TextField("注記", text: Binding(get: { waypoint.note ?? "" }, set: { waypoint.note = $0 })) }
                    row("保存フォルダ") { folderSelection }
                    row("緯度/経度") { Text(formatted(waypoint.latitude, latitude: true) + ", " + formatted(waypoint.longitude, latitude: false)).font(.caption.monospacedDigit()).minimumScaleFactor(0.5).lineLimit(1) }
                    HStack(spacing: 4) {
                        ForEach(0..<3) { index in
                            Button { format = index } label: {
                                Text(["度", "度分", "度分秒"][index])
                                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                                    .background(format == index ? Color(white: 0.36) : Color(white: 0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(.plain).accessibilityIdentifier("coordinate-format-\(index)")
                        }
                    }.padding(.horizontal, 6).padding(.vertical, 4)
                    Button { keyboardPresented = true } label: {
                        Label("キーボード入力", systemImage: "keyboard")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered).tint(.orange).padding(.horizontal, 8)
                        .accessibilityIdentifier("coordinate-keyboard")
                    HStack(spacing: 0) {
                        axisButton(true)
                        axisButton(false)
                    }
                    CoordinateWheel(value: coordinate, latitude: latitudeSelected, format: format)
                        .id("\(latitudeSelected)-\(format)").frame(maxWidth: .infinity).frame(height: 210).background(Color(white: 0.11))
                    row("マーク") {
                        VStack(alignment: .leading, spacing: 10) {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 10) {
                                ForEach(symbols, id: \.0) { symbol, title in
                                    Button { waypoint.markSymbol = symbol; waypoint.markText = nil } label: {
                                        VStack(spacing: 3) { WaypointMarkIcon(symbol: symbol); Text(title).font(.caption2) }.frame(minWidth: 38, minHeight: 48)
                                            .foregroundStyle(selectedColor.wrappedValue)
                                            .background((waypoint.markText ?? "").isEmpty && (waypoint.markSymbol ?? "flag.fill") == symbol ? Color.white.opacity(0.2) : .clear)
                                    }.accessibilityLabel(title)
                                }
                            }
                            TextField("絵文字・文字も入力できます", text: Binding(get: { waypoint.markText ?? "" }, set: { waypoint.markText = String($0.prefix(2)) }))
                                .textFieldStyle(.roundedBorder).accessibilityLabel("自由なマーク")
                        }
                    }
                    row("カラー") { ColorPicker("自由に選ぶ", selection: selectedColor, supportsOpacity: false) }
                    row("プレビュー") {
                        HStack {
                            if let text = waypoint.markText, !text.isEmpty { Text(text).font(.title) }
                            else { WaypointMarkIcon(symbol: waypoint.markSymbol ?? "flag.fill") }
                            Text(waypoint.name).fixedSize(horizontal: false, vertical: true)
                        }.foregroundStyle(selectedColor.wrappedValue)
                    }
                    row("マップ") { Text("保存後、地図に表示します").font(.caption) }
                    row("操作") {
                        Button("保存してナビゲート") { save(waypoint, true); dismiss() }.buttonStyle(.borderedProminent).tint(.orange).foregroundStyle(.black)
                    }
                }
            }
        }.sheet(isPresented: $keyboardPresented) {
            CoordinateKeyboardEditor(latitude: waypoint.latitude, longitude: waypoint.longitude, format: format) { lat, lon in
                waypoint.latitude = lat; waypoint.longitude = lon
            }
        }.onAppear { if (waypoint.group ?? "").isEmpty { waypoint.group=defaultFolder } }.background(.black).foregroundStyle(.white).preferredColorScheme(.dark)
    }
    private func axisButton(_ latitude: Bool) -> some View {
        Button { latitudeSelected = latitude } label: {
            VStack(alignment: latitude ? .leading : .trailing, spacing: 3) {
                Text(formatted(latitude ? waypoint.latitude : waypoint.longitude, latitude: latitude)).font(.system(size: 23, weight: .bold, design: .monospaced)).minimumScaleFactor(0.5).lineLimit(1).foregroundStyle(.orange)
                Text(latitude ? "緯度" : "経度").font(.caption).foregroundStyle(.white)
            }.padding(8).frame(maxWidth: .infinity).background(latitudeSelected == latitude ? Color(white: 0.16) : .black)
        }
    }
}

// Keyboard entry is transactional: a cancel or invalid draft never moves a saved waypoint.
private struct CoordinateKeyboardEditor: View {
    @Environment(\.dismiss) private var dismiss
    let latitude: Double
    let longitude: Double
    let format: Int
    let apply: (Double, Double) -> Void
    @State private var latFields: [String]
    @State private var lonFields: [String]
    @State private var latDirection: String
    @State private var lonDirection: String
    @FocusState private var focusedField: String?

    init(latitude: Double, longitude: Double, format: Int, apply: @escaping (Double, Double) -> Void) {
        self.latitude = latitude; self.longitude = longitude; self.format = format; self.apply = apply
        _latFields = State(initialValue: CoordinateInput.keyboardParts(latitude, latitude: true, format: format))
        _lonFields = State(initialValue: CoordinateInput.keyboardParts(longitude, latitude: false, format: format))
        _latDirection = State(initialValue: latitude.sign == .minus ? "S" : "N")
        _lonDirection = State(initialValue: longitude.sign == .minus ? "W" : "E")
    }
    private var labels: [String] { format == 0 ? ["度"] : format == 1 ? ["度", "分（小数4桁）"] : ["度", "分", "秒"] }
    private func resolved(_ original: Double, fields: [String], direction: String, isLat: Bool) -> Double? {
        let originalDirection = isLat ? (original.sign == .minus ? "S" : "N") : (original.sign == .minus ? "W" : "E")
        if direction == originalDirection && fields == CoordinateInput.keyboardParts(original, latitude: isLat, format: format) {
            return original
        }
        return CoordinateInput.keyboardValue(fields, direction: direction, latitude: isLat, format: format)
    }
    private var latValue: Double? { resolved(latitude, fields: latFields, direction: latDirection, isLat: true) }
    private var lonValue: Double? { resolved(longitude, fields: lonFields, direction: lonDirection, isLat: false) }
    private func fields(_ isLat: Bool, values: Binding<[String]>, direction: Binding<String>) -> some View {
        Section(isLat ? "緯度" : "経度") {
            ForEach(labels.indices, id: \.self) { index in
                let fieldID = "coordinate-\(isLat ? "lat" : "lon")-\(index)"
                HStack {
                    Text(labels[index])
                    Spacer()
                    TextField(labels[index], text: values[index])
                        .keyboardType(format == 0 || index == labels.count - 1 ? .decimalPad : .numberPad)
                        .multilineTextAlignment(.trailing).monospacedDigit()
                        .focused($focusedField, equals: fieldID)
                        .accessibilityIdentifier(fieldID)
                    Button {
                        values[index].wrappedValue = ""
                        focusedField = fieldID
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(isLat ? "緯度" : "経度")\(labels[index])をクリア")
                    .accessibilityIdentifier("clear-\(fieldID)")
                }
            }
            Picker("方角", selection: direction) {
                ForEach(isLat ? ["N", "S"] : ["E", "W"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                fields(true, values: $latFields, direction: $latDirection)
                fields(false, values: $lonFields, direction: $lonDirection)
                if latValue == nil || lonValue == nil {
                    Text("有効な座標を入力してください（分・秒は60未満）").foregroundStyle(.red)
                }
            }.navigationTitle("座標を入力（\(["度", "度分", "度分秒"][format])）")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("適用") {
                            guard let lat = latValue, let lon = lonValue else { return }
                            apply(lat, lon); dismiss()
                        }.disabled(latValue == nil || lonValue == nil)
                    }
                }
        }.preferredColorScheme(.dark).tint(.orange)
    }
}

func waypointColor(_ name: String?) -> Color {
    if let name, name.hasPrefix("#"), name.count == 7, let rgb = UInt32(name.dropFirst(), radix: 16) {
        return Color(.sRGB, red: Double((rgb >> 16) & 255)/255, green: Double((rgb >> 8) & 255)/255, blue: Double(rgb & 255)/255, opacity: 1)
    }
    switch name { case "red": return .red; case "green": return .green; case "blue": return .blue; case "purple": return .purple; case "cyan": return .cyan; default: return .orange }
}

/// A single native picker prevents adjacent SwiftUI wheels from stealing touches.
struct CoordinateWheel: UIViewRepresentable {
    @Binding var value: Double
    let latitude: Bool
    let format: Int
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIPickerView {
        let picker = UIPickerView(); picker.dataSource = context.coordinator; picker.delegate = context.coordinator
        picker.accessibilityLabel = latitude ? "緯度ホイール" : "経度ホイール"
        picker.reloadAllComponents()
        return picker
    }
    func updateUIView(_ picker: UIPickerView, context: Context) {
        context.coordinator.parent = self
        let rows = context.coordinator.rows
        // Format/axis changes recreate the native picker via .id. Avoid reloading
        // every time a wheel moves; reloads interrupt the gesture and selection.
        for (component, row) in rows.enumerated() where picker.selectedRow(inComponent: component) != row {
            picker.selectRow(row, inComponent: component, animated: false)
        }
    }
    final class Coordinator: NSObject, UIPickerViewDataSource, UIPickerViewDelegate {
        var parent: CoordinateWheel
        init(_ parent: CoordinateWheel) { self.parent = parent }
        var maximum: Int { parent.latitude ? 90 : 180 }
        var rows: [Int] { CoordinateInput.wheelRows(parent.value, latitude: parent.latitude, format: parent.format) }
        func numberOfComponents(in pickerView: UIPickerView) -> Int { parent.format == 0 ? 8 : parent.format == 1 ? 7 : 6 }
        func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
            if component == 0 { return maximum + 1 }
            if component == numberOfComponents(in: pickerView)-1 { return 2 }
            if parent.format != 0 && component == 1 { return 60 }
            if parent.format == 2 && component == 2 { return 60 }
            return 10
        }
        func pickerView(_ pickerView: UIPickerView, widthForComponent component: Int) -> CGFloat {
            let count = numberOfComponents(in: pickerView)
            let weights = (0..<count).map { index -> CGFloat in
                if index == 0 { return 1.6 }
                if index == 1 && parent.format != 0 { return 1.35 }
                if index == 2 && parent.format == 2 { return 1.35 }
                return 1
            }
            return max(20, (pickerView.bounds.width - CGFloat(3 * count)) * weights[component] / weights.reduce(0, +))
        }
        func pickerView(_ pickerView: UIPickerView, viewForRow row: Int, forComponent component: Int, reusing view: UIView?) -> UIView {
            let label = (view as? UILabel) ?? UILabel(); label.textAlignment = .center; label.textColor = .white
            label.font = .monospacedDigitSystemFont(ofSize: 23, weight: .medium)
            label.adjustsFontSizeToFitWidth = true; label.minimumScaleFactor = 0.6
            if component == numberOfComponents(in: pickerView)-1 { label.text = parent.latitude ? (row == 0 ? "N" : "S") : (row == 0 ? "E" : "W") }
            else if component == 0 { label.text = "\(row)°" }
            else if parent.format != 0 && component == 1 { label.text = "\(row)" + (parent.format == 1 ? "." : "′") }
            else if parent.format == 2 && component == 2 { label.text = "\(row)." }
            else { label.text = String(row) }
            return label
        }
        func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
            let count = numberOfComponents(in: pickerView)
            let values = (0..<count).map { pickerView.selectedRow(inComponent: $0) }
            parent.value = CoordinateInput.wheelValue(values, latitude: parent.latitude, format: parent.format)
        }
    }
}
