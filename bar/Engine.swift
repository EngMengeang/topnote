// The program behind the bar, when TopNote is an app: it starts and ends with the app, and starts again if it ever stops.
import Foundation

final class Engine {
    static let python = Bundle.main.resourceURL?.appendingPathComponent("python/bin/python3.12")
    static let inside = Bundle.main.bundleIdentifier != nil && python.map { FileManager.default.isExecutableFile(atPath: $0.path) } ?? false
    static let data = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("TopNote")

    let token = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()  // only the bar and the program know it
    var ready: () -> Void = {}, stopped: () -> Void = {}, trouble: (String) -> Void = { _ in }
    private var process: Process?, door: Pipe?, began = Date.distantPast, ending = false, said = false, words = Data()

    func start() {
        let p = Process(), way = Pipe(), out = Pipe(), resources = Bundle.main.resourceURL!
        try? FileManager.default.createDirectory(at: Engine.data, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        p.executableURL = Engine.python
        // -B: never write into the app, or its seal breaks. -E and -s: only the Python inside the app.
        p.arguments = ["-B", "-E", "-s", "-u", "-X", "utf8", resources.appendingPathComponent("app/telenote.py").path, "--engine"]
        p.environment = ProcessInfo.processInfo.environment.merging(["TELENOTE_TOKEN": token, "TOPNOTE_DATA": Engine.data.path]) { $1 }
        p.standardInput = way
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        words = Data()
        said = false
        out.fileHandleForReading.readabilityHandler = { [weak self] file in
            let new = file.availableData
            if new.isEmpty { file.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.hear(new) }
        }
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async { self?.ended() } }
        began = Date()
        do { try p.run() } catch { return trouble("TopNote could not start: \(error.localizedDescription)") }
        process = p
        door = way
    }

    private func hear(_ new: Data) {
        words.append(new)
        while let end = words.firstIndex(of: 10) {
            let line = String(decoding: words[words.startIndex..<end], as: UTF8.self)
            words.removeSubrange(words.startIndex...end)
            if line.hasPrefix("ready ") { ready() }
            if line.hasPrefix("problem ") { said = true; trouble(line.dropFirst(8).replacingOccurrences(of: "\\n", with: "\n")) }
        }
    }

    private func ended() {
        process = nil
        guard !ending, !said else { return }
        stopped()
        if Date().timeIntervalSince(began) > 5 { start() } else { trouble("TopNote could not start. Download it again from github.com/EngMengeang/topnote.") }
    }

    // The program sees its door close, saves, and closes its own Chrome.
    func stop() {
        ending = true
        try? door?.fileHandleForWriting.close()
        let end = Date().addingTimeInterval(9)
        while let p = process, p.isRunning, Date() < end { usleep(50_000) }
        if let p = process, p.isRunning { p.terminate() }
    }
}
