// Local network play is not written for Linux and Windows yet: nothing listens, is found or connects.
@_exported import Foundation
public enum POSIXErrorCode: Int32 { case EADDRINUSE = 98 }
public enum NWError: Error { case posix(POSIXErrorCode), dns(Int32), tls(Int32) }
public struct IPv4Address: Hashable {
    let text: String
    public init?(_ s: String) { let p = s.split(separator: ".", omittingEmptySubsequences: false); guard p.count == 4, p.allSatisfy({ UInt8($0) != nil }) else { return nil }; text = s }
}
public struct IPv6Address: Hashable {
    let text: String
    public init?(_ s: String) {
        let a = s.split(separator: "%", maxSplits: 1).first.map(String.init) ?? "", p = a.split(separator: ":", omittingEmptySubsequences: false)
        let short = a.components(separatedBy: "::").count - 1
        guard p.count >= 3, p.count <= 8 + short, short == 1 || short == 0 && p.count == 8, p.allSatisfy({ $0.count <= 4 && $0.allSatisfy(\.isHexDigit) }) else { return nil }
        text = s
    }
}
public enum NWEndpoint: Hashable {
    public enum Host: Hashable, ExpressibleByStringLiteral {
        case name(String, Int?), ipv4(IPv4Address), ipv6(IPv6Address)
        public init(_ s: String) { self = .name(s, nil) }
        public init(stringLiteral s: String) { self = .name(s, nil) }
    }
    public struct Port: Hashable { public let rawValue: UInt16; public init?(rawValue: UInt16) { self.rawValue = rawValue } }
    case hostPort(host: Host, port: Port)
    case service(name: String, type: String, domain: String, interface: Int?)
}
public class NWProtocolOptions {}
public enum NWProtocolIP { public final class Options: NWProtocolOptions { public enum Version { case any, v4, v6 }; public var version = Version.any } }
public final class NWParameters {
    public final class Stack { public var internetProtocol: NWProtocolOptions? = NWProtocolIP.Options() }
    public var allowLocalEndpointReuse = false, requiredLocalEndpoint: NWEndpoint?, includePeerToPeer = false
    public let defaultProtocolStack = Stack()
    public init() {}
    public static var udp: NWParameters { NWParameters() }
}
public final class NWConnection {
    public enum State { case setup, waiting(NWError), preparing, ready, failed(NWError), cancelled }
    public enum Completion { case idempotent, contentProcessed((NWError?) -> Void) }
    public let endpoint: NWEndpoint
    public var stateUpdateHandler: ((State) -> Void)?
    public init(to: NWEndpoint, using: NWParameters) { endpoint = to }
    public init(host: NWEndpoint.Host, port: NWEndpoint.Port, using: NWParameters) { endpoint = .hostPort(host: host, port: port) }
    public func start(queue: DispatchQueue) {}
    public func cancel() {}
    public func send(content: Data?, completion: Completion) {}
    public func receiveMessage(completion: @escaping (Data?, Int?, Bool, NWError?) -> Void) {}
}
public final class NWListener {
    public enum State { case setup, waiting(NWError), ready, failed(NWError), cancelled }
    public struct Service { public init(name: String, type: String) {} }
    public var service: Service?, port: NWEndpoint.Port?
    public var newConnectionHandler: ((NWConnection) -> Void)?, stateUpdateHandler: ((State) -> Void)?
    public init(using: NWParameters) throws { throw NWError.dns(0) }
    public init(using: NWParameters, on: NWEndpoint.Port) throws { throw NWError.dns(0) }
    public func start(queue: DispatchQueue) {}
    public func cancel() {}
}
public final class NWBrowser {
    public enum State { case setup, ready, waiting(NWError), failed(NWError), cancelled }
    public enum Descriptor { case bonjour(type: String, domain: String?) }
    public struct Result: Hashable { public let endpoint: NWEndpoint }
    public var browseResultsChangedHandler: ((Set<Result>, Set<Result>) -> Void)?, stateUpdateHandler: ((State) -> Void)?
    public init(for: Descriptor, using: NWParameters) {}
    public func start(queue: DispatchQueue) {}
    public func cancel() {}
}
public struct NWPath { public enum Status { case satisfied, unsatisfied, requiresConnection }; public var status = Status.satisfied }
/// Takes the network to be there; a fetch that fails says otherwise.
public final class NWPathMonitor {
    public var pathUpdateHandler: ((NWPath) -> Void)?
    public init() {}
    public func start(queue: DispatchQueue) {}
    public func cancel() {}
}
// Foundation off Apple's systems cannot compress, so saved map data is kept as it is.
extension NSData {
    public enum CompressionAlgorithm { case zlib }
    public func compressed(using: CompressionAlgorithm) throws -> NSData { self }
    public func decompressed(using: CompressionAlgorithm) throws -> NSData { self }
}
