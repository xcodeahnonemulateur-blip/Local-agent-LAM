import Foundation
import Network
import Darwin

/// Bonjour only supplies candidate LAN addresses. Every candidate still needs the saved TLS pin and bearer token.
final class LocalDiscovery: NSObject, NetServiceDelegate {
    var onEndpoints: (([String: [String]]) -> Void)?
    private(set) var pins: [String: String] = [:]
    private var browser: NWBrowser?
    private var services: [NetService] = []
    private var endpoints: [String: Set<String>] = [:]

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters.tcp; parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjour(type: "_saraya._tcp", domain: "local."), using: parameters)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            self.services.forEach { $0.stop() }; self.services = []; self.endpoints = [:]; self.pins = [:]
            self.onEndpoints?([:])
            for result in results.prefix(8) {
                guard case let .service(name, type, domain, _) = result.endpoint else { continue }
                let service = NetService(domain: domain, type: type, name: name)
                service.delegate = self; self.services.append(service); service.resolve(withTimeout: 5)
            }
        }
        self.browser = browser
        browser.start(queue: .main)
    }
    func stop() {
        browser?.cancel(); browser = nil
        services.forEach { $0.stop() }; services = []; endpoints = [:]; onEndpoints?([:])
    }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard (1...65535).contains(sender.port), let txt = sender.txtRecordData(),
              let desktopBytes = NetService.dictionary(fromTXTRecord: txt)["desktopId"],
              let desktopID = String(data: desktopBytes, encoding: .utf8), UUID(uuidString: desktopID) != nil else { return }
        if let raw = NetService.dictionary(fromTXTRecord: txt)["pin"], let pin = String(data: raw, encoding: .utf8),
           pin.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil { pins[desktopID] = pin }
        for address in sender.addresses ?? [] {
            let host: String? = address.withUnsafeBytes { bytes in
                guard let pointer = bytes.baseAddress?.assumingMemoryBound(to: sockaddr.self),
                      Int32(pointer.pointee.sa_family) == AF_INET else { return nil }
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                guard getnameinfo(pointer, socklen_t(address.count), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
                return String(cString: buffer)
            }
            if let host, SarayaProtocol.isLocalIPv4(host) { endpoints[desktopID, default: []].insert("https://\(host):\(sender.port)") }
        }
        onEndpoints?(endpoints.mapValues { $0.sorted() })
    }
}
