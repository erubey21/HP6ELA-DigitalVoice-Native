// SPDX-License-Identifier: GPL-3.0-or-later
// AllStarLink node address lookup (phase G). The nodes.allstarlink.org zone publishes, for every active node,
// SRV _iax._udp.<node>.nodes.allstarlink.org (priority, weight, IAX port, target) plus A and TXT records
// (https://allstarlink.github.io/adv-topics/dns-servers). Nodes do not all listen on 4569, so the SRV record is read
// first; without one the node name and the default port 4569 are used. Lookup through dnssd (Apple platforms).
import Foundation
#if canImport(dnssd)
import dnssd
#endif

public struct NodeAddress: Equatable, Sendable {
    public var host: String
    public var port: UInt16
    public var viaSRV: Bool
    public init(host: String, port: UInt16, viaSRV: Bool) { self.host = host; self.port = port; self.viaSRV = viaSRV }
}

public struct SRVRecord: Equatable, Sendable {
    public var priority: UInt16, weight: UInt16, port: UInt16
    public var target: String
    public init(priority: UInt16, weight: UInt16, port: UInt16, target: String) {
        self.priority = priority; self.weight = weight; self.port = port; self.target = target
    }
}

public enum NodeResolver {
    /// SRV RDATA (RFC 2782): priority, weight, port (16 bits each) and the uncompressed target name.
    public static func parseSRV(_ b: [UInt8]) -> SRVRecord? {
        guard b.count >= 7 else { return nil }
        let pr = UInt16(b[0]) << 8 | UInt16(b[1]), w = UInt16(b[2]) << 8 | UInt16(b[3]), port = UInt16(b[4]) << 8 | UInt16(b[5])
        var i = 6, labels: [String] = []
        while i < b.count {
            let n = Int(b[i])
            i += 1
            if n == 0 { break }
            guard n < 64, i + n <= b.count else { return nil }         // compression pointers are not valid here
            labels.append(String(decoding: b[i..<i + n], as: UTF8.self))
            i += n
        }
        let target = labels.joined(separator: ".")
        guard port > 0, !target.isEmpty, target.count <= 253 else { return nil }
        return SRVRecord(priority: pr, weight: w, port: port, target: target)
    }

    /// Lowest priority, then highest weight (deterministic: a node normally publishes a single record).
    public static func pick(_ r: [SRVRecord]) -> SRVRecord? {
        r.min { a, b in a.priority != b.priority ? a.priority < b.priority : a.weight > b.weight }
    }

    public static func resolve(_ profile: AllStarProfile, timeout: TimeInterval = 4) async -> NodeAddress {
        guard profile.usesNodeDNS else { return NodeAddress(host: profile.host, port: profile.port, viaSRV: false) }
        let records = await querySRV("_iax._udp.\(profile.node).nodes.allstarlink.org", timeout: timeout)
        if let r = pick(records) { return NodeAddress(host: r.target, port: r.port, viaSRV: true) }
        return NodeAddress(host: profile.host, port: profile.port, viaSRV: false)
    }

    #if canImport(dnssd)
    private final class Query: @unchecked Sendable {
        let queue: DispatchQueue
        var ref: DNSServiceRef?
        var records: [SRVRecord] = []
        var done = false
        var continuation: CheckedContinuation<[SRVRecord], Never>?
        init(queue: DispatchQueue) { self.queue = queue }
        /// Runs on `queue`. Releases the dnssd reference and the retain taken for the callback context.
        func finish() {
            guard !done else { return }
            done = true
            if let ref { DNSServiceRefDeallocate(ref) }
            ref = nil
            continuation?.resume(returning: records)
            continuation = nil
            Unmanaged.passUnretained(self).release()
        }
    }

    static func querySRV(_ name: String, timeout: TimeInterval) async -> [SRVRecord] {
        await withCheckedContinuation { (cont: CheckedContinuation<[SRVRecord], Never>) in
            let queue = DispatchQueue(label: "net.hp6ela.allstar.dns")
            let q = Query(queue: queue)
            q.continuation = cont
            queue.async {
                let ctx = Unmanaged.passRetained(q).toOpaque()
                var ref: DNSServiceRef?
                let err = DNSServiceQueryRecord(&ref, 0, 0, name, UInt16(kDNSServiceType_SRV), UInt16(kDNSServiceClass_IN),
                    { _, flags, _, errorCode, _, _, _, rdlen, rdata, _, context in
                        guard let context else { return }
                        let q = Unmanaged<Query>.fromOpaque(context).takeUnretainedValue()
                        if errorCode == DNSServiceErrorType(kDNSServiceErr_NoError), let rdata {
                            let bytes = Array(UnsafeRawBufferPointer(start: rdata, count: Int(rdlen)))
                            if let r = NodeResolver.parseSRV(bytes) { q.records.append(r) }
                        }
                        if flags & DNSServiceFlags(kDNSServiceFlagsMoreComing) == 0 { q.queue.async { q.finish() } }
                    }, ctx)
                guard err == DNSServiceErrorType(kDNSServiceErr_NoError), let ref else { q.finish(); return }
                q.ref = ref
                DNSServiceSetDispatchQueue(ref, queue)
                queue.asyncAfter(deadline: .now() + timeout) { q.finish() }
            }
        }
    }
    #else
    static func querySRV(_ name: String, timeout: TimeInterval) async -> [SRVRecord] { [] }
    #endif
}
