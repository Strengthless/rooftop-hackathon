import Foundation
import Darwin

enum WiFiAddress {
    static func ipv4(interfaceNames: Set<String>) -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0 else { return nil }
        defer { freeifaddrs(addresses) }
        var item = addresses
        while let current = item {
            defer { item = current.pointee.ifa_next }
            let entry = current.pointee
            guard interfaceNames.contains(String(cString: entry.ifa_name)),
                  let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let result = String(cString: host)
            if PairingCode.validIPv4(result) { return result }
        }
        return nil
    }
}
