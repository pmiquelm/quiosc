import os

extension Logger {
    static let refresh = Logger(subsystem: "com.miquelmir.quiosc", category: "refresh")
    static let limits = Logger(subsystem: "com.miquelmir.quiosc", category: "limits")
    static let reading = Logger(subsystem: "com.miquelmir.quiosc", category: "reading")
    static let monitor = Logger(subsystem: "com.miquelmir.quiosc.monitor", category: "monitor")
    static let shield = Logger(subsystem: "com.miquelmir.quiosc.shield", category: "shield")
}
