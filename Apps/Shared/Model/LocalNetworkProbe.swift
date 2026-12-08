import Foundation
import Network

enum LocalNetworkStatus: Equatable, Sendable {
    case unknown, checking, granted, denied
}

/// Apple has no API that asks "is Local Network allowed?". The supported way is to try a local
/// operation and look at the result (Apple TN3179, docs/protocol/SOURCES.md S-006). We advertise a
/// Bonjour service and browse for it: finding ourselves means allowed; the browser waiting with
/// `PolicyDenied` means the user said no. The first run also makes iOS show the permission prompt.
///
/// Unverified on a real device: run the morning checklist in the PR.
final class LocalNetworkProbe: @unchecked Sendable {
    /// Must also be listed in NSBonjourServices (project.yml).
    static let serviceType = "_psstream._tcp"
    /// dns_sd.h `kDNSServiceErr_PolicyDenied` (S-006).
    private static let policyDenied: DNSServiceErrorType = -65570

    // Everything below is touched only on `queue`.
    private let queue = DispatchQueue(label: "com.keanechi.psstream.localnetwork")
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var continuation: CheckedContinuation<LocalNetworkStatus, Never>?

    func run(timeout: TimeInterval = 8) async -> LocalNetworkStatus {
        await withCheckedContinuation { continuation in
            queue.async { self.start(continuation, timeout: timeout) }
        }
    }

    private func start(_ continuation: CheckedContinuation<LocalNetworkStatus, Never>, timeout: TimeInterval) {
        self.continuation = continuation

        do {
            let listener = try NWListener(using: .tcp)
            listener.service = NWListener.Service(name: "psstream-\(UUID().uuidString.prefix(8))", type: Self.serviceType)
            listener.newConnectionHandler = { connection in connection.cancel() }
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed = state { self?.finish(.unknown) }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            finish(.unknown)
            return
        }

        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .waiting(let error), .failed(let error):
                if case .dns(let code) = error, code == Self.policyDenied {
                    self?.finish(.denied)
                }
            default:
                break
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            if !results.isEmpty { self?.finish(.granted) }
        }
        browser.start(queue: queue)
        self.browser = browser

        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(.unknown)
        }
    }

    /// Called on `queue` only. Resumes once; later calls are ignored.
    private func finish(_ status: LocalNetworkStatus) {
        guard let continuation else { return }
        self.continuation = nil
        listener?.cancel()
        browser?.cancel()
        listener = nil
        browser = nil
        continuation.resume(returning: status)
    }
}
