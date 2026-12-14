#if DEBUG
import Foundation

/// Debug-only: prints where Mapbox keeps its tile cache and whether the app can
/// actually write there. Added to chase the "tile_store … SQLITE_CANTOPEN"
/// warnings; remove once that is understood.
enum MapboxStorageDiagnostics {
    static func log() {
        let fm = FileManager.default
        print("=== Mapbox storage diagnostics ===")
        #if targetEnvironment(simulator)
        print("running on: simulator")
        #else
        print("running on: device, iOSAppOnMac=\(ProcessInfo.processInfo.isiOSAppOnMac)")
        #endif

        let roots: [(String, FileManager.SearchPathDirectory)] = [
            ("Application Support", .applicationSupportDirectory),
            ("Caches", .cachesDirectory),
            ("Library", .libraryDirectory),
        ]
        for (label, dir) in roots {
            guard let root = fm.urls(for: dir, in: .userDomainMask).first else { continue }
            let exists = fm.fileExists(atPath: root.path)
            print("[\(label)] \(root.path) exists=\(exists) writable=\(fm.isWritableFile(atPath: root.path))")
            guard exists, let items = fm.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]) else { continue }
            for case let url as URL in items where url.path.contains(".mapbox") || url.path.lowercased().contains("tile") {
                let attrs = try? fm.attributesOfItem(atPath: url.path)
                let size = attrs?[.size] as? Int ?? 0
                let protection = attrs?[.protectionKey] as? FileProtectionType
                print("   \(url.path.replacingOccurrences(of: root.path, with: "…")) size=\(size) writable=\(fm.isWritableFile(atPath: url.path)) protection=\(protection?.rawValue ?? "-")")
            }
        }

        // Can we create a folder and a file where Mapbox would?
        if let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            let probe = support.appendingPathComponent(".mapbox-probe", isDirectory: true)
            do {
                try fm.createDirectory(at: probe, withIntermediateDirectories: true)
                let file = probe.appendingPathComponent("probe.txt")
                try Data("ok".utf8).write(to: file)
                try fm.removeItem(at: probe)
                print("probe: can create folders and files in Application Support")
            } catch {
                print("probe FAILED in Application Support:", error)
            }
        }
        print("=== end ===")
    }
}
#endif
