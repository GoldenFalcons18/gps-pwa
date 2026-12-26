import Foundation

enum CoordinateInput {
    static func decimal(degrees: String, minutes: String, direction: String, isLatitude: Bool) -> Double? {
        let degreeText = degrees.trimmingCharacters(in: .whitespacesAndNewlines)
        let minuteText = minutes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !degreeText.isEmpty, degreeText.allSatisfy({ "0123456789".contains($0) }),
              let degree = Int(degreeText), !minuteText.isEmpty,
              minuteText.allSatisfy({ "0123456789.".contains($0) }),
              let minute = Double(minuteText), minute.isFinite,
              (0...(isLatitude ? 90 : 180)).contains(degree), (0..<60).contains(minute),
              degree != (isLatitude ? 90 : 180) || minute == 0,
              (isLatitude ? ["N", "S"] : ["E", "W"]).contains(direction) else { return nil }
        let value = Double(degree) + minute / 60
        return direction == "S" || direction == "W" ? -value : value
    }

    // Straight-line distance at current SOG; below ~0.5 kt the estimate is hidden.
    static func ete(distanceMeters: Double?, speedMps: Double?) -> String {
        guard let distance = distanceMeters, distance.isFinite, distance >= 0 else { return "--:--:--" }
        if distance == 0 { return "00:00:00" }
        guard let speed = speedMps, speed.isFinite, speed >= 0.25 else { return "--:--:--" }
        let seconds = ceil(distance / speed)
        guard seconds.isFinite, seconds <= 2_147_483_647 else { return "--:--:--" }
        let total = Int(seconds)
        return String(format: "%02d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
    }

    static func format(_ value: Double, isLatitude: Bool) -> String {
        guard value.isFinite else { return "—" }
        var degrees = Int(abs(value).rounded(.down))
        var minutes = (abs(value) - Double(degrees)) * 60
        if minutes >= 59.99995 { degrees += 1; minutes = 0 }
        let direction = isLatitude ? (value < 0 ? "S" : "N") : (value < 0 ? "W" : "E")
        return String(format: "%d°%.4f′%@", locale: Locale(identifier: "en_US_POSIX"), degrees, minutes, direction)
    }
    static func distance(_ meters: Double, metric: Bool) -> String {
        if !metric { return String(format: "%.2f nm", meters / 1852) }
        return meters < 1000 ? String(format: "%.0f m", meters) : String(format: "%.2f km", meters / 1000)
    }

    static func destination(latitude: Double, longitude: Double, bearing: Double, meters: Double) -> (latitude: Double, longitude: Double) {
        let a = latitude * .pi / 180, b = longitude * .pi / 180
        let h = bearing * .pi / 180, d = meters / 6371000
        let x = asin(min(1, max(-1, sin(a)*cos(d) + cos(a)*sin(d)*cos(h))))
        let y = b + atan2(sin(h)*sin(d)*cos(a), cos(d)-sin(a)*sin(x))
        return (x * 180 / .pi, (y * 180 / .pi + 540).truncatingRemainder(dividingBy: 360) - 180)
    }

    static let boatScreenFraction = 0.72
    static func followCenter(latitude: Double, longitude: Double, heading: Double, mapHeight: Double, pointsPerCm: Double, metersPerCm: Double = 200) -> (latitude: Double, longitude: Double) {
        let ahead = mapHeight * (boatScreenFraction - 0.5) * metersPerCm / pointsPerCm
        return destination(latitude: latitude, longitude: longitude, bearing: heading, meters: ahead)
    }

    static func wheelRows(_ value: Double, latitude: Bool, format: Int) -> [Int] {
        let maximum = latitude ? 90 : 180
        let scale = format == 0 ? 1000000 : format == 1 ? 600000 : 360000
        let total = min(maximum * scale, Int((abs(value) * Double(scale)).rounded()))
        let degrees = total / scale, remainder = total % scale
        let sign = value.sign == .minus ? 1 : 0
        if format == 0 { return [degrees] + (0..<6).map { remainder / Int(pow(10.0, Double(5-$0))) % 10 } + [sign] }
        if format == 1 { return [degrees, remainder / 10000, remainder / 1000 % 10, remainder / 100 % 10, remainder / 10 % 10, remainder % 10, sign] }
        return [degrees, remainder / 6000, remainder / 100 % 60, remainder / 10 % 10, remainder % 10, sign]
    }
    static func wheelValue(_ rows: [Int], latitude: Bool, format: Int) -> Double {
        var result = Double(rows[0])
        if format == 0 { for index in 1...6 { result += Double(rows[index]) / pow(10, Double(index)) } }
        else if format == 1 { result += (Double(rows[1]) + Double(rows[2]*1000 + rows[3]*100 + rows[4]*10 + rows[5])/10000) / 60 }
        else { result += Double(rows[1])/60 + (Double(rows[2]) + Double(rows[3]*10 + rows[4])/100)/3600 }
        result = min(Double(latitude ? 90 : 180), result)
        return rows.last == 1 ? -result : result
    }

    // The editable fields correspond exactly to the chosen coordinate notation.
    static func keyboardParts(_ value: Double, latitude: Bool, format: Int) -> [String] {
        let rows = wheelRows(value, latitude: latitude, format: format)
        if format == 0 { return [String(rows[0]) + "." + rows[1...6].map { String($0) }.joined()] }
        if format == 1 { return [String(rows[0]), String(rows[1]) + "." + rows[2...5].map { String($0) }.joined()] }
        return [String(rows[0]), String(rows[1]), String(rows[2]) + "." + rows[3...4].map { String($0) }.joined()]
    }

    static func keyboardValue(_ parts: [String], direction: String, latitude: Bool, format: Int) -> Double? {
        guard (0...2).contains(format), parts.count == format + 1,
              (latitude ? ["N","S"] : ["E","W"]).contains(direction) else { return nil }
        func number(_ input: String, integer: Bool) -> Double? {
            let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.allSatisfy({ (integer ? "0123456789" : "0123456789.").contains($0) }),
                  let parsed = Double(value), parsed.isFinite, parsed >= 0 else { return nil }
            return parsed
        }
        guard let degrees = number(parts[0], integer: format != 0) else { return nil }
        var minutes = 0.0, seconds = 0.0
        if format >= 1 {
            guard let value = number(parts[1], integer: format == 2), value < 60 else { return nil }
            minutes = value
        }
        if format == 2 {
            guard let value = number(parts[2], integer: false), value < 60 else { return nil }
            seconds = value
        }
        let maximum = latitude ? 90.0 : 180.0
        guard degrees <= maximum, degrees < maximum || (minutes == 0 && seconds == 0) else { return nil }
        let decimal = degrees + minutes / 60 + seconds / 3600
        guard decimal <= maximum else { return nil }
        return direction == "S" || direction == "W" ? -decimal : decimal
    }

    struct HeadingReading {
        let heading: Double
        let trueHeading: Double?
        let magnetic: Bool
    }
    static func normalizeHeading(_ value: Double) -> Double {
        (value.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }
    // Unwrapped angles keep 359 -> 1 a two-degree animation, not a full reverse turn.
    static func unwrapHeading(from previous: Double, to target: Double) -> Double {
        previous + normalizeHeading(target - previous + 180) - 180
    }
    static func headingReference(preferGps: Bool, magnetic: Double?, trueHeading: Double?, course: Double?, speed: Double?) -> HeadingReading? {
        let mag = magnetic.flatMap { $0.isFinite && $0 >= 0 ? normalizeHeading($0) : nil }
        let trueNorth = trueHeading.flatMap { $0.isFinite && $0 >= 0 ? normalizeHeading($0) : nil }
        let gps = course.flatMap { value -> Double? in
            guard value.isFinite, value >= 0, let speed, speed.isFinite, speed >= 0.25 else { return nil }
            return normalizeHeading(value)
        }
        if preferGps, let gps { return HeadingReading(heading: gps, trueHeading: gps, magnetic: false) }
        if let mag { return HeadingReading(heading: mag, trueHeading: trueNorth, magnetic: true) }
        return preferGps ? gps.map { HeadingReading(heading: $0, trueHeading: $0, magnetic: false) } : nil
    }
}