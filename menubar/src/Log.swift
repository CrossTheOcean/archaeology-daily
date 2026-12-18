import Foundation

final class Log {
    static let shared = Log()

    private let path: String
    private let queue = DispatchQueue(label: "com.crosstheocean.archaeologydaily.log")
    private let maxBytes = 200 * 1024
    private let formatter: DateFormatter

    private init() {
        Paths.ensureDirs()
        path = Paths.logsDir + "/app.log"
        formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    }

    func info(_ message: String) { write("INFO", message) }
    func warn(_ message: String) { write("WARN", message) }
    func error(_ message: String) { write("ERROR", message) }

    private func write(_ level: String, _ message: String) {
        let line = "\(formatter.string(from: Date())) [\(level)] \(message)\n"
        queue.async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            if let attrs = try? fm.attributesOfItem(atPath: self.path),
               let size = attrs[.size] as? Int, size > self.maxBytes {
                try? fm.removeItem(atPath: self.path)
            }
            guard let data = line.data(using: .utf8) else { return }
            if let handle = FileHandle(forWritingAtPath: self.path) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: URL(fileURLWithPath: self.path))
            }
        }
    }
}
