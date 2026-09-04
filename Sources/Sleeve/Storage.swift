import Foundation

enum Storage {

    static let directory: URL = {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Sleeve", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func fileURL(_ name: String) -> URL {
        directory.appendingPathComponent(name)
    }

    static let imagesDirectory: URL = {
        let dir = directory.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static func imageURL(_ name: String) -> URL {
        imagesDirectory.appendingPathComponent(name)
    }

    @discardableResult
    static func writeImage(_ data: Data, named name: String) -> Bool {
        do {
            try data.write(to: imageURL(name), options: .atomic)
            return true
        } catch {
            NSLog("Sleeve: failed to save screenshot: \(error)")
            return false
        }
    }

    static func removeImage(named name: String) {
        try? FileManager.default.removeItem(at: imageURL(name))
    }

    static func pruneImages(keeping names: Set<String>) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: imagesDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }

        for url in entries where !names.contains(url.lastPathComponent) {
            try? fm.removeItem(at: url)
        }
    }

    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }

    private static let io = DispatchQueue(label: "io.github.avsak.sleeve.storage", qos: .utility)

    static func save<T: Encodable & Sendable>(_ value: T, to url: URL) {
        io.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(value) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    static func flush() {
        io.sync {}
    }
}
