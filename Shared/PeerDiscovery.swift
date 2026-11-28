import Foundation
import Network

/// A fresh browse avoids retaining a service's former USB or interface route.
/// Stop browsing before connecting, as peer-to-peer browsing competes for airtime.
final class PeerDiscovery {
    private var browser: NWBrowser?
    private var deadline: DispatchWorkItem?
    private let queue: DispatchQueue

    init(queue: DispatchQueue = .main) { self.queue = queue }

    func find(_ id: UUID, timeout: TimeInterval = 5, completion: @escaping (Result<NWEndpoint, Error>) -> Void) {
        stop()
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: PairingCode.serviceType, domain: nil), using: parameters)
        self.browser = browser
        var finished = false
        let finish: (Result<NWEndpoint, Error>) -> Void = { [weak self, weak browser] result in
            guard let self, let browser, self.browser === browser, !finished else { return }
            finished = true
            self.stop()
            completion(result)
        }
        browser.browseResultsChangedHandler = { results, _ in
            let matches = results.filter { result in
                if case .service(let name, _, _, _) = result.endpoint { return name.caseInsensitiveCompare(id.uuidString) == .orderedSame }
                return false
            }.sorted { a, b in
                a.interfaces.contains(where: { $0.type == .wifi }) && !b.interfaces.contains(where: { $0.type == .wifi })
            }
            if let found = matches.first { finish(.success(found.endpoint)) }
        }
        browser.stateUpdateHandler = { state in if case .failed(let error) = state { finish(.failure(error)) } }
        let deadline = DispatchWorkItem {
            finish(.failure(NSError(domain: "ControlPivotDiscovery", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Your Mac wasn’t found over Wi-Fi. Check Local Network access on both devices."])))
        }
        self.deadline = deadline
        queue.asyncAfter(deadline: .now() + timeout, execute: deadline)
        browser.start(queue: queue)
    }

    func stop() {
        deadline?.cancel(); deadline = nil
        browser?.stateUpdateHandler = nil; browser?.browseResultsChangedHandler = nil
        browser?.cancel(); browser = nil
    }

    deinit { deadline?.cancel(); browser?.cancel() }
}
