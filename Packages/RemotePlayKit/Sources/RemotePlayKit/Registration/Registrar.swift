import Foundation
import Network

/// Talks to a console over the network for pairing and wake. Pure message logic lives in
/// `Registration` and `DiscoveryMessage`; this is only I/O (Network.framework).
public enum Registrar {
    /// Full PIN registration. S-011 pairing.md 2-4.
    public static func register(host: String, pin: UInt32, accountID: UInt64) async throws(RegistrationError) -> RegistrationResult {
        // 1. SRC3 probe, about 3 s for a RES3 reply. S-011 pairing.md 2.
        let reply: [UInt8]
        do {
            reply = try await exchange(host: host, port: Registration.port, using: .udp, send: Registration.probe, timeout: .seconds(3))
        } catch {
            throw .noResponder
        }
        guard reply.starts(with: Registration.probeReplyPrefix) else { throw .noResponder }
        // 2. The console needs a moment before it accepts the request. S-011 pairing.md 2 (about 100 ms).
        try? await Task.sleep(for: .milliseconds(100))

        var ambassador = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, 16, &ambassador) == errSecSuccess else { throw .network("no random bytes") }
        let request = Registration.request(pin: pin, accountID: accountID, ambassador: ambassador)
        let response: [UInt8]
        do {
            response = try await exchange(host: host, port: Registration.port, using: .tcp, send: request.data, timeout: .seconds(10), readToEnd: true)
        } catch {
            throw .network(String(describing: error))
        }
        return try Registration.parseResponse(response, crypt: request.crypt)
    }

    /// WAKEUP to UDP 9302, sent twice 0.6 s apart as the official app does (S-010; S-011 pairing.md 5).
    public static func wake(host: String, credential: String) async throws {
        let message = Array(DiscoveryMessage.wakeRequest(credential: credential))
        for attempt in 0..<2 {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(600)) }
            _ = try await exchange(host: host, port: DiscoveryMessage.port, using: .udp, send: message, timeout: .seconds(2), expectReply: false)
        }
    }

    enum ExchangeError: Error { case timedOut, closed }

    /// Connect, send once, then read one datagram (UDP) or until the peer closes (TCP, `readToEnd`).
    static func exchange(host: String, port: UInt16, using parameters: NWParameters, send: [UInt8],
                         timeout: Duration, readToEnd: Bool = false, expectReply: Bool = true) async throws -> [UInt8] {
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: parameters)
        let queue = DispatchQueue(label: "psstream.registrar")
        defer { connection.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once(continuation)
            queue.asyncAfter(deadline: .now() + .milliseconds(Int(timeout / .milliseconds(1)))) {
                once.finish(.failure(ExchangeError.timedOut))
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: Data(send), completion: .contentProcessed { error in
                        if let error { once.finish(.failure(error)); return }
                        guard expectReply else { once.finish(.success([])); return }
                        receive(on: connection, into: [], readToEnd: readToEnd, once: once)
                    })
                case .failed(let error), .waiting(let error):
                    once.finish(.failure(error))
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    private static func receive(on connection: NWConnection, into buffer: [UInt8], readToEnd: Bool, once: Once) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
            let buffer = buffer + (data.map(Array.init) ?? [])
            if let error { once.finish(buffer.isEmpty ? .failure(error) : .success(buffer)); return }
            if !readToEnd || isComplete { once.finish(.success(buffer)); return }
            receive(on: connection, into: buffer, readToEnd: readToEnd, once: once)
        }
    }

    /// Resumes a continuation exactly once (timeout and completion race).
    private final class Once: @unchecked Sendable {
        private var continuation: CheckedContinuation<[UInt8], Error>?
        private let lock = NSLock()
        init(_ continuation: CheckedContinuation<[UInt8], Error>) { self.continuation = continuation }
        func finish(_ result: Result<[UInt8], Error>) {
            lock.lock(); let c = continuation; continuation = nil; lock.unlock()
            c?.resume(with: result)
        }
    }
}
