/*
    Apple's SimplePing sample code, lightly trimmed.
    Source: https://developer.apple.com/library/archive/samplecode/SimplePing/
    License: Apple sample code license — free to use/modify.
*/

import Foundation
import Darwin

@objc public protocol SimplePingDelegate: AnyObject {
    @objc optional func simplePing(_ pinger: SimplePing, didStartWithAddress address: Data)
    @objc optional func simplePing(_ pinger: SimplePing, didFailWithError error: Error)
    @objc optional func simplePing(_ pinger: SimplePing, didSendPacket packet: Data, sequenceNumber: UInt16)
    @objc optional func simplePing(_ pinger: SimplePing, didFailToSendPacket packet: Data, sequenceNumber: UInt16, error: Error)
    @objc optional func simplePing(_ pinger: SimplePing, didReceivePingResponsePacket packet: Data, sequenceNumber: UInt16)
    @objc optional func simplePing(_ pinger: SimplePing, didReceiveUnexpectedPacket packet: Data)
}

public class SimplePing: NSObject {

    public enum AddressStyle {
        case any
        case icmPv4
        case icmPv6
    }

    public let hostName: String
    public var addressStyle: AddressStyle = .any
    public weak var delegate: SimplePingDelegate?
    public private(set) var hostAddress: Data?
    public var hostAddressFamily: sa_family_t {
        guard let addr = hostAddress, addr.count >= MemoryLayout<sockaddr>.size else {
            return sa_family_t(AF_UNSPEC)
        }
        return addr.withUnsafeBytes { ptr -> sa_family_t in
            ptr.baseAddress!.assumingMemoryBound(to: sockaddr.self).pointee.sa_family
        }
    }
    public let identifier: UInt16
    public private(set) var nextSequenceNumber: UInt16 = 0
    private var nextSequenceNumberHasWrapped = false

    private var host: CFHost?
    private var socket: CFSocket?

    public init(hostName: String) {
        self.hostName = hostName
        self.identifier = UInt16.random(in: 0...UInt16.max)
    }

    public func start() {
        var ctx = CFHostClientContext(version: 0,
                                      info: Unmanaged.passUnretained(self).toOpaque(),
                                      retain: nil, release: nil, copyDescription: nil)
        let host = CFHostCreateWithName(nil, hostName as CFString).takeRetainedValue()
        CFHostSetClient(host, { (h, _, errorPtr, info) in
            guard let info = info else { return }
            let me = Unmanaged<SimplePing>.fromOpaque(info).takeUnretainedValue()
            me.hostResolutionDone()
        }, &ctx)
        CFHostScheduleWithRunLoop(host, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        var streamError = CFStreamError()
        if !CFHostStartInfoResolution(host, .addresses, &streamError) {
            stop()
            delegate?.simplePing?(self, didFailWithError: NSError(domain: kCFErrorDomainCFNetwork as String, code: Int(CFNetworkErrors.cfHostErrorUnknown.rawValue), userInfo: nil))
            return
        }
        self.host = host
    }

    private func hostResolutionDone() {
        guard let host = host else { return }
        var resolved: DarwinBoolean = false
        let addresses = CFHostGetAddressing(host, &resolved)?.takeUnretainedValue() as? [Data] ?? []
        if !resolved.boolValue || addresses.isEmpty {
            stop()
            delegate?.simplePing?(self, didFailWithError: NSError(domain: "SimplePing", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法解析主机"]))
            return
        }
        var chosen: Data? = nil
        for addr in addresses {
            let fam = addr.withUnsafeBytes { $0.baseAddress!.assumingMemoryBound(to: sockaddr.self).pointee.sa_family }
            switch addressStyle {
            case .any:
                chosen = addr
            case .icmPv4:
                if fam == sa_family_t(AF_INET) { chosen = addr }
            case .icmPv6:
                if fam == sa_family_t(AF_INET6) { chosen = addr }
            }
            if chosen != nil { break }
        }
        guard let address = chosen else {
            stop()
            delegate?.simplePing?(self, didFailWithError: NSError(domain: "SimplePing", code: -2, userInfo: [NSLocalizedDescriptionKey: "未找到匹配地址族"]))
            return
        }
        self.hostAddress = address
        startSocket()
    }

    private func startSocket() {
        guard let address = hostAddress else { return }
        let fam = hostAddressFamily
        let proto: Int32 = (fam == sa_family_t(AF_INET6)) ? IPPROTO_ICMPV6 : IPPROTO_ICMP
        let fd = Darwin.socket(Int32(fam), SOCK_DGRAM, proto)
        if fd < 0 {
            let err = errno
            stop()
            delegate?.simplePing?(self, didFailWithError: NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: nil))
            return
        }
        var ctx = CFSocketContext(version: 0,
                                  info: Unmanaged.passUnretained(self).toOpaque(),
                                  retain: nil, release: nil, copyDescription: nil)
        let s = CFSocketCreateWithNative(nil, fd, CFSocketCallBackType.readCallBack.rawValue, { (sock, _, _, data, info) in
            guard let info = info else { return }
            let me = Unmanaged<SimplePing>.fromOpaque(info).takeUnretainedValue()
            me.readData()
        }, &ctx)
        self.socket = s
        _ = address // keep
        let rls = CFSocketCreateRunLoopSource(nil, s, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), rls, CFRunLoopMode.commonModes)
        delegate?.simplePing?(self, didStartWithAddress: address)
    }

    public func stop() {
        if let h = host {
            CFHostSetClient(h, nil, nil)
            CFHostUnscheduleFromRunLoop(h, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            host = nil
        }
        if let s = socket {
            CFSocketInvalidate(s)
            socket = nil
        }
        hostAddress = nil
    }

    // MARK: - ICMP packets

    private struct ICMPHeader {
        var type: UInt8
        var code: UInt8
        var checksum: UInt16
        var identifier: UInt16
        var sequenceNumber: UInt16
    }

    private static let ICMPv4TypeEchoRequest: UInt8 = 8
    private static let ICMPv4TypeEchoReply: UInt8 = 0
    private static let ICMPv6TypeEchoRequest: UInt8 = 128
    private static let ICMPv6TypeEchoReply: UInt8 = 129

    public func sendPing(data: Data? = nil) {
        guard let address = hostAddress, let socket = socket else { return }
        let payload = data ?? "iNetTools-ping".data(using: .utf8)!
        let isV6 = hostAddressFamily == sa_family_t(AF_INET6)
        let seq = nextSequenceNumber
        let typeVal: UInt8 = isV6 ? Self.ICMPv6TypeEchoRequest : Self.ICMPv4TypeEchoRequest

        var header = ICMPHeader(type: typeVal, code: 0, checksum: 0,
                                identifier: identifier.bigEndian,
                                sequenceNumber: seq.bigEndian)
        var packet = Data()
        withUnsafeBytes(of: &header) { packet.append(contentsOf: $0) }
        packet.append(payload)

        if !isV6 {
            let checksum = Self.checksum(of: packet)
            packet.withUnsafeMutableBytes { raw in
                raw.baseAddress!.advanced(by: 2).assumingMemoryBound(to: UInt16.self).pointee = checksum
            }
        }

        let result = packet.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> CFSocketError in
            let cfData = CFDataCreate(nil, raw.baseAddress!.assumingMemoryBound(to: UInt8.self), packet.count)
            let cfAddr = address as CFData
            return CFSocketSendData(socket, cfAddr, cfData, 1.0)
        }

        if result == .success {
            delegate?.simplePing?(self, didSendPacket: packet, sequenceNumber: seq)
        } else {
            delegate?.simplePing?(self, didFailToSendPacket: packet, sequenceNumber: seq,
                                  error: NSError(domain: "SimplePing", code: Int(result.rawValue), userInfo: [NSLocalizedDescriptionKey: "发送失败"]))
        }

        nextSequenceNumber &+= 1
        if nextSequenceNumber == 0 { nextSequenceNumberHasWrapped = true }
    }

    private func readData() {
        guard let socket = socket else { return }
        var buffer = [UInt8](repeating: 0, count: 65535)
        let fd = CFSocketGetNative(socket)
        let n = recv(fd, &buffer, buffer.count, 0)
        guard n > 0 else { return }
        let data = Data(bytes: buffer, count: n)

        let isV6 = hostAddressFamily == sa_family_t(AF_INET6)
        if isV6 {
            if let seq = Self.icmpV6Sequence(in: data, expectedID: identifier) {
                delegate?.simplePing?(self, didReceivePingResponsePacket: data, sequenceNumber: seq)
            } else {
                delegate?.simplePing?(self, didReceiveUnexpectedPacket: data)
            }
        } else {
            if let seq = Self.icmpV4Sequence(in: data, expectedID: identifier) {
                delegate?.simplePing?(self, didReceivePingResponsePacket: data, sequenceNumber: seq)
            } else {
                delegate?.simplePing?(self, didReceiveUnexpectedPacket: data)
            }
        }
    }

    private static func icmpV4Sequence(in packet: Data, expectedID: UInt16) -> UInt16? {
        guard packet.count >= 20 + 8 else { return nil }
        let ihl = Int(packet[0] & 0x0F) * 4
        guard packet.count >= ihl + 8 else { return nil }
        let icmp = packet.advanced(by: ihl)
        let type = icmp[0]
        guard type == ICMPv4TypeEchoReply else { return nil }
        let identifier = UInt16(icmp[4]) << 8 | UInt16(icmp[5])
        let seq = UInt16(icmp[6]) << 8 | UInt16(icmp[7])
        guard identifier == expectedID else { return nil }
        return seq
    }

    private static func icmpV6Sequence(in packet: Data, expectedID: UInt16) -> UInt16? {
        guard packet.count >= 8 else { return nil }
        let type = packet[0]
        guard type == ICMPv6TypeEchoReply else { return nil }
        let identifier = UInt16(packet[4]) << 8 | UInt16(packet[5])
        let seq = UInt16(packet[6]) << 8 | UInt16(packet[7])
        guard identifier == expectedID else { return nil }
        return seq
    }

    private static func checksum(of data: Data) -> UInt16 {
        var sum: UInt32 = 0
        let count = data.count
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let ptr = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            var i = 0
            while i < count - 1 {
                let word = (UInt16(ptr[i]) << 8) | UInt16(ptr[i + 1])
                sum &+= UInt32(word)
                i += 2
            }
            if count % 2 == 1 {
                sum &+= UInt32(ptr[count - 1]) << 8
            }
        }
        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) &+ (sum >> 16)
        }
        let result = ~UInt16(sum & 0xFFFF)
        // Byte-swap to network order for storage
        return result.bigEndian
    }
}
