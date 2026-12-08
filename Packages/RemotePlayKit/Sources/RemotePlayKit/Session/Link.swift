import Foundation
import Network

/// A started NWConnection with async send/receive. TCP returns byte chunks, UDP whole datagrams.
final class Link: @unchecked Sendable {
    let connection: NWConnection
    private let queue = DispatchQueue(label: "psstream.link")

    init(host: String, port: UInt16, udp: Bool) {
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: udp ? .udp : .tcp)
    }

    func start(timeout: Duration = .seconds(5)) async throws {
        try await withTimeout(timeout) { [connection, queue] in
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                let once = OnceFlag()
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: if once.take() { c.resume() }
                    case .failed(let e), .waiting(let e): if once.take() { c.resume(throwing: e) }
                    case .cancelled: if once.take() { c.resume(throwing: CancellationError()) }
                    default: break
                    }
                }
                connection.start(queue: queue)
            }
        }
    }

    func send(_ bytes: [UInt8]) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(bytes), completion: .contentProcessed { error in
                if let error { c.resume(throwing: error) } else { c.resume() }
            })
        }
    }

    /// Queue a datagram without waiting. Calls made in order go out in order, which keeps our key
    /// positions increasing on the wire (crypto.md 4.3); awaiting each send let them interleave.
    func sendNow(_ bytes: [UInt8]) {
        connection.send(content: Data(bytes), completion: .idempotent)
    }

    /// Next chunk (TCP) or datagram (UDP). Empty means the peer closed; an empty read that isn't the end reads again.
    func receive() async throws -> [UInt8] {
        while true {
            let (bytes, closed) = try await withCheckedThrowingContinuation { (c: CheckedContinuation<([UInt8], Bool), Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
                    if let error { c.resume(throwing: error); return }
                    c.resume(returning: (data.map(Array.init) ?? [], isComplete))
                }
            }
            if !bytes.isEmpty || closed { return bytes }
        }
    }

    func cancel() { connection.cancel() }
}

final class OnceFlag: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func take() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

struct TimeoutError: Error {}

func withTimeout<T: Sendable>(_ duration: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask { try await Task.sleep(for: duration); throw TimeoutError() }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}
