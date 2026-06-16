import Foundation
import OSLog

enum AppLogger {
    static let camera = Logger(subsystem: Bundle.main.bundleIdentifier ?? "LUTCamera", category: "camera")
    static let rendering = Logger(subsystem: Bundle.main.bundleIdentifier ?? "LUTCamera", category: "rendering")
    static let lut = Logger(subsystem: Bundle.main.bundleIdentifier ?? "LUTCamera", category: "lut")
    static let ui = Logger(subsystem: Bundle.main.bundleIdentifier ?? "LUTCamera", category: "ui")
    static let storage = Logger(subsystem: Bundle.main.bundleIdentifier ?? "LUTCamera", category: "storage")
}
