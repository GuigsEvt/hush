import Foundation
import Testing
@testable import HushCore

/// Process lifecycle against a fake backend (Fixtures/fake_backend.py run by /usr/bin/python3).
@MainActor @Suite(.serialized) struct BackendClientTests {
    func client(mode: String = "normal", maxRestarts: Int = 5) -> BackendClient {
        let script = Bundle.module.url(forResource: "Fixtures/fake_backend", withExtension: "py")!
        let cmd = BackendCommand(executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script.path],
                                 environment: ["FAKE_MODE": mode])
        return BackendClient(command: cmd, maxRestarts: maxRestarts, backoff: { _ in .milliseconds(50) })
    }

    func waitFor(_ timeout: Duration = .seconds(10), _ cond: () -> Bool) async throws {
        let clock = ContinuousClock(), end = clock.now + timeout
        while !cond() {
            if clock.now > end { Issue.record("timed out"); return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func requestResponseAndEvents() async throws {
        let c = client()
        var events: [BackendEvent] = []
        c.onEvent = { events.append($0) }
        c.start()
        try await waitFor { c.status == .running }
        let echoed: [String: String] = try await c.request("echo", args: ["hello": "world"])
        #expect(echoed == ["hello": "world"])
        #expect(events.contains(.ready(version: "9.9")) && events.contains(.level(0.5)))
        await #expect(throws: BackendError.failed("nope")) { try await c.call("fail") }
        c.stop()
        #expect(c.status == .stopped && !c.isRunning)
        await #expect(throws: BackendError.notRunning) { try await c.call("echo") }
    }

    @Test func restartsAfterCrash() async throws {
        let c = client()
        var statuses: [BackendClient.Status] = []
        c.onStatus = { statuses.append($0) }
        c.start()
        try await waitFor { c.status == .running }
        let pid1: Int = try await c.request("pid")
        await #expect(throws: BackendError.notRunning) { try await c.call("crash") }
        try await waitFor { c.status == .running && c.isRunning }
        let pid2: Int = try await c.request("pid")
        #expect(pid1 != pid2)
        #expect(statuses.contains(.restarting(attempt: 1)))
        c.stop()
    }

    @Test func givesUpAfterMaxRestarts() async throws {
        let c = client(mode: "crash", maxRestarts: 3)
        var restarts = 0
        c.onStatus = { if case .restarting = $0 { restarts += 1 } }
        c.start()
        try await waitFor { if case .failed = c.status { true } else { false } }
        guard case .failed(let message) = c.status else { return }
        #expect(restarts == 3)
        #expect(message.contains("exit 2") && message.contains("boom"))
    }

    @Test func stopEndsTheProcess() async throws {
        let c = client()
        c.start()
        try await waitFor { c.status == .running }
        let pid: Int32 = try await c.request("pid")
        c.stop()
        #expect(kill(pid, 0) != 0)  // gone
    }
}
