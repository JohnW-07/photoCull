import CoreGraphics
import Foundation
import ImageIO

public enum MetadataLoader {
    /// Header-only read. Never throws: unreadable file → `.empty`.
    public static func load(_ url: URL) -> ShotMetadata {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return .empty
        }

        guard let props = CGImageSourceCopyPropertiesAtIndex(
            source, 0, [kCGImageSourceShouldCache: false] as CFDictionary
        ) as? [String: Any] else {
            return .empty
        }

        let orientation = (props[kCGImagePropertyOrientation as String] as? Int) ?? 1
        let exifDict = props[kCGImagePropertyExifDictionary as String] as? [String: Any]

        return ShotMetadata(
            captureDate: captureDate(from: exifDict),
            shutter: shutter(from: exifDict),
            aperture: aperture(from: exifDict),
            iso: iso(from: exifDict),
            focalLength: focalLength(from: exifDict),
            pixelSize: pixelSize(from: props, orientation: orientation)
        )
    }

    private static func captureDate(from exifDict: [String: Any]?) -> Date? {
        guard let exifDict = exifDict,
              let dateStr = exifDict[kCGImagePropertyExifDateTimeOriginal as String] as? String else {
            return nil
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone.current

        guard let baseDate = formatter.date(from: dateStr) else { return nil }

        var subsecFraction = 0.0
        if let subsecStr = exifDict[kCGImagePropertyExifSubsecTimeOriginal as String] as? String {
            if let subsecValue = Double(subsecStr) {
                subsecFraction = subsecValue / pow(10.0, Double(subsecStr.count))
            }
        }
        return baseDate.addingTimeInterval(subsecFraction)
    }

    private static func shutter(from exifDict: [String: Any]?) -> String? {
        guard let exifDict = exifDict,
              let exposureTime = exifDict[kCGImagePropertyExifExposureTime as String] as? NSNumber else {
            return nil
        }

        let exposure = exposureTime.doubleValue
        guard exposure.isFinite && exposure > 0 else { return nil }

        if exposure < 1.0 {
            let denominator = Int((1.0 / exposure).rounded())
            return "1/\(denominator)"
        } else {
            if exposure == exposure.rounded() {
                return "\(Int(exposure))s"
            } else {
                return String(format: "%.1fs", exposure).replacingOccurrences(of: ".0s", with: "s")
            }
        }
    }

    private static func aperture(from exifDict: [String: Any]?) -> Double? {
        guard let exifDict = exifDict,
              let fNumber = exifDict[kCGImagePropertyExifFNumber as String] as? NSNumber else {
            return nil
        }
        return fNumber.doubleValue
    }

    private static func iso(from exifDict: [String: Any]?) -> Int? {
        guard let exifDict = exifDict,
              let isoArray = exifDict[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber],
              !isoArray.isEmpty else {
            return nil
        }
        return isoArray[0].intValue
    }

    private static func focalLength(from exifDict: [String: Any]?) -> Double? {
        guard let exifDict = exifDict,
              let focalLength = exifDict[kCGImagePropertyExifFocalLength as String] as? NSNumber else {
            return nil
        }
        return focalLength.doubleValue
    }

    private static func pixelSize(from props: [String: Any], orientation: Int) -> CGSize? {
        guard let width = props[kCGImagePropertyPixelWidth as String] as? Int,
              let height = props[kCGImagePropertyPixelHeight as String] as? Int else {
            return nil
        }
        if orientation >= 5 && orientation <= 8 {
            return CGSize(width: height, height: width)
        } else {
            return CGSize(width: width, height: height)
        }
    }

    /// All indices 0..<count ordered nearest-first from `index` (ties: higher index first).
    public static func order(count: Int, from index: Int) -> [Int] {
        guard count > 0 else { return [] }
        guard index >= 0 && index < count else { return [] }

        var result: [Int] = []
        result.append(index)

        var distance = 1
        while result.count < count {
            // Try forward first (higher index)
            if index + distance < count {
                result.append(index + distance)
            }
            if result.count >= count { break }

            // Then backward
            if index - distance >= 0 {
                result.append(index - distance)
            }

            distance += 1
        }

        return result
    }
}
