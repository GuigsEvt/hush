import Foundation

/// How to start the backend.
public struct BackendCommand: Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    public var directory: URL?

    public init(executable: URL, arguments: [String], environment: [String: String] = [:], directory: URL? = nil) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.directory = directory
    }

    /// The Python runtime embedded in the app bundle, or, when run from the source tree
    /// (`swift run`), the repository's venv. HUSH_PYTHON / HUSH_BACKEND_DIR override both.
    public static func resolve(bundle: Bundle = .main, sourceFile: String = #filePath) -> BackendCommand {
        let env = ProcessInfo.processInfo.environment
        let resources = bundle.resourceURL
        let embedded = resources?.appendingPathComponent("python/bin/python3")
        let repo = URL(fileURLWithPath: sourceFile)  // macos/Sources/HushCore/BackendClient.swift
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

        let python: URL
        let backendDir: URL
        if let p = env["HUSH_PYTHON"], let d = env["HUSH_BACKEND_DIR"] {
            python = URL(fileURLWithPath: p)
            backendDir = URL(fileURLWithPath: d)
        } else if let embedded, FileManager.default.isExecutableFile(atPath: embedded.path), let resources {
            python = embedded
            backendDir = resources.appendingPathComponent("backend")
        } else {
            python = repo.appendingPathComponent("venv/bin/python")
            backendDir = repo
        }
        return BackendCommand(executable: python, arguments: ["-m", "hush_backend"],
                              environment: ["PYTHONPATH": backendDir.path, "PYTHONUNBUFFERED": "1",
                                            "PYTHONDONTWRITEBYTECODE": "1"],
                              directory: backendDir)
    }
}

public enum BackendError: Error, LocalizedError, Equatable {
    case notRunning
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notRunning: "The backend is not running."
        case .failed(let message): message
        }
    }
}

/// Starts the Python backend, talks JSON lines with it, restarts it when it crashes
/// (exponential backoff, `maxRestarts` attempts, then `.failed`) and stops it on demand.
@MainActor
public final class BackendClient {
    public enum Status: Equatable, Sendable {
        case stopped, starting, running
        case restarting(attempt: Int)
        case failed(String)
    }

    public var onEvent: ((BackendEvent) -> Void)?
    public var onStatus: ((Status) -> Void)?
    public private(set) var status: Status = .stopped {
        didSet { if status != oldValue { onStatus?(status) } }
    }
    /// Last lines the backend wrote on stderr.
    public private(set) var stderrTail: [String] = []

    private let command: BackendCommand
    private let maxRestarts: Int
    private let backoff: @Sendable (Int) -> Duration
    /// A process that stays up this long resets the restart counter.
    private let stableAfter: TimeInterval
    private var process: Process?
    private var stdin: FileHandle?
    private var startedAt = Date()
    private var attempts = 0
    private var stopping = false
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<Data, Error>] = [:]

    public init(command: BackendCommand, maxRestarts: Int = 5, stableAfter: TimeInterval = 60,
                backoff: @escaping @Sendable (Int) -> Duration = { .seconds(1 << min($0 - 1, 5)) }) {
        self.command = command
        self.maxRestarts = maxRestarts
        self.stableAfter = stableAfter
        self.backoff = backoff
    }

    public var isRunning: Bool { process?.isRunning ?? false }

    public func start() {
        stopping = false
        attempts = 0
        launch()
    }

    private func launch() {
        status = attempts == 0 ? .starting : .restarting(attempt: attempts)
        let p = Process()
        p.executableURL = command.executable
        p.arguments = command.arguments
        p.environment = ProcessInfo.processInfo.environment.merging(command.environment) { $1 }
        p.currentDirectoryURL = command.directory
        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = errPipe

        let out = LineSplitter { [weak self] line in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(line) } }
        }
        outPipe.fileHandleForReading.readabilityHandler = { h in out.feed(h.availableData) }
        let err = LineSplitter { [weak self] line in
            let text = String(decoding: line, as: UTF8.self)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.appendStderr(text) } }
        }
        errPipe.fileHandleForReading.readabilityHandler = { h in err.feed(h.availableData) }
        p.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            // Main queue is FIFO: the last stdout lines are handled before the termination.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.terminated(proc, code: code) } }
        }
        do {
            try p.run()
        } catch {
            appendStderr("cannot start \(command.executable.path): \(error.localizedDescription)")
            terminated(p, code: -1)
            return
        }
        process = p
        stdin = inPipe.fileHandleForWriting
        startedAt = Date()
    }

    private func appendStderr(_ line: String) {
        stderrTail.append(line)
        if stderrTail.count > 40 { stderrTail.removeFirst(stderrTail.count - 40) }
    }

    private func receive(_ line: Data) {
        guard let env = try? Wire.decoder.decode(Wire.Envelope.self, from: line) else { return }
        if let name = env.event {
            if name == "ready" { status = .running }
            if let event = try? Wire.event(name, line: line) { onEvent?(event) }
        } else if let id = env.id, let cont = pending.removeValue(forKey: id) {
            if env.ok == true { cont.resume(returning: line) } else { cont.resume(throwing: BackendError.failed(env.error ?? "error")) }
        }
    }

    private func terminated(_ proc: Process, code: Int32) {
        guard proc === process || process == nil else { return }
        process = nil
        stdin = nil
        let waiting = pending
        pending = [:]
        waiting.values.forEach { $0.resume(throwing: BackendError.notRunning) }
        if stopping {
            status = .stopped
            return
        }
        if Date().timeIntervalSince(startedAt) > stableAfter { attempts = 0 }
        attempts += 1
        if attempts > maxRestarts {
            let detail = stderrTail.suffix(5).joined(separator: "\n")
            status = .failed("The backend stopped (exit \(code)) and could not be restarted." + (detail.isEmpty ? "" : "\n\(detail)"))
            return
        }
        status = .restarting(attempt: attempts)
        let delay = backoff(attempts)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !self.stopping, self.process == nil else { return }
            self.launch()
        }
    }

    /// Closes stdin (the backend exits on EOF), then terminates and finally kills it if it lingers.
    /// Blocks up to `timeout`: meant for app termination.
    public func stop(timeout: TimeInterval = 3) {
        stopping = true
        guard let p = process else { status = .stopped; return }
        try? stdin?.close()
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { usleep(20_000) }
        if p.isRunning { p.terminate() }
        let killAt = Date().addingTimeInterval(1)
        while p.isRunning && Date() < killAt { usleep(20_000) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        process = nil
        status = .stopped
    }

    // MARK: Requests

    @discardableResult
    public func request<R: Decodable & Sendable, A: Encodable>(_ cmd: String, args: A, as: R.Type = R.self) async throws -> R {
        let line = try await send(cmd, args: args)
        return try Wire.decoder.decode(Wire.Result<R>.self, from: line).result
    }

    public func request<R: Decodable & Sendable>(_ cmd: String, as: R.Type = R.self) async throws -> R {
        try await request(cmd, args: Empty(), as: R.self)
    }

    /// For commands whose result is null or ignored.
    public func call<A: Encodable>(_ cmd: String, args: A) async throws {
        _ = try await send(cmd, args: args)
    }

    public func call(_ cmd: String) async throws {
        _ = try await send(cmd, args: Empty())
    }

    private func send<A: Encodable>(_ cmd: String, args: A) async throws -> Data {
        guard let stdin, isRunning else { throw BackendError.notRunning }
        let id = nextID
        nextID += 1
        var data = try Wire.encoder.encode(Wire.Request(id: id, cmd: cmd, args: args))
        data.append(0x0A)
        return try await withCheckedThrowingContinuation { cont in
            pending[id] = cont
            do {
                try stdin.write(contentsOf: data)
            } catch {
                pending.removeValue(forKey: id)
                cont.resume(throwing: BackendError.notRunning)
            }
        }
    }
}

/// Splits a byte stream into lines. Called serially by one readability handler.
final class LineSplitter: @unchecked Sendable {
    private var buffer = Data()
    private let onLine: @Sendable (Data) -> Void

    init(onLine: @escaping @Sendable (Data) -> Void) { self.onLine = onLine }

    func feed(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        buffer.append(chunk)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            if !line.isEmpty { onLine(Data(line)) }
        }
    }
}
