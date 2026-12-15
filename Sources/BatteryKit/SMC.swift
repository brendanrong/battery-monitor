import Foundation
import IOKit

/// Read-only client for the System Management Controller. It never writes a key.
public final class SMCReader {
    private var connection: io_connect_t = 0
    private static let structSize = 80
    private static let selector: UInt32 = 2
    private static let commandReadBytes: UInt8 = 5
    private static let commandReadKeyInfo: UInt8 = 9

    // Offsets inside the 80-byte SMC parameter block.
    private enum Offset {
        static let key = 0
        static let dataSize = 28
        static let dataType = 32
        static let result = 40
        static let command = 42
        static let bytes = 48
    }

    public init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    public struct Value: Equatable {
        public let type: String
        public let bytes: [UInt8]
    }

    public func read(_ key: String) -> Value? {
        guard key.utf8.count == 4 else { return nil }
        var info = [UInt8](repeating: 0, count: Self.structSize)
        Self.put32(&info, Offset.key, Self.fourCC(key))
        info[Offset.command] = Self.commandReadKeyInfo
        guard let infoOut = call(info), infoOut[Offset.result] == 0 else { return nil }

        let size = Self.get32(infoOut, Offset.dataSize)
        let typeCode = Self.get32(infoOut, Offset.dataType)
        guard size > 0, size <= 32 else { return nil }

        var request = [UInt8](repeating: 0, count: Self.structSize)
        Self.put32(&request, Offset.key, Self.fourCC(key))
        Self.put32(&request, Offset.dataSize, size)
        request[Offset.command] = Self.commandReadBytes
        guard let out = call(request), out[Offset.result] == 0 else { return nil }

        let typeBytes = [UInt8(typeCode >> 24), UInt8((typeCode >> 16) & 0xff), UInt8((typeCode >> 8) & 0xff), UInt8(typeCode & 0xff)]
        let type = String(bytes: typeBytes, encoding: .ascii) ?? ""
        return Value(type: type, bytes: Array(out[Offset.bytes..<(Offset.bytes + Int(size))]))
    }

    /// Hottest battery cell sensor in degrees Celsius.
    public func batteryTemperature() -> Double? {
        let readings = ["TB0T", "TB1T", "TB2T"]
            .compactMap { read($0) }
            .compactMap { Self.decodeTemperature($0) }
            .filter { $0 > 0 && $0 < 100 }
        return readings.max()
    }

    /// Adapter power and battery power as the sensors read right now.
    public func livePower() -> LivePower? {
        guard let adapter = read("PDTR").flatMap(Self.decodeFloat),
              let battery = read("SBAP").flatMap(Self.decodeFloat) else { return nil }
        return LivePower(adapterSensorW: adapter, batterySensorW: battery)
    }

    /// A little-endian 32-bit float, the type the power and temperature sensors use.
    public static func decodeFloat(_ value: Value) -> Double? {
        guard value.type == "flt ", value.bytes.count == 4 else { return nil }
        let bits = UInt32(value.bytes[0]) | UInt32(value.bytes[1]) << 8 | UInt32(value.bytes[2]) << 16 | UInt32(value.bytes[3]) << 24
        return Double(Float(bitPattern: bits))
    }

    public static func decodeTemperature(_ value: Value) -> Double? {
        switch value.type {
        case "flt ":
            return decodeFloat(value)
        case "sp78":
            guard value.bytes.count == 2 else { return nil }
            let raw = Int16(bitPattern: UInt16(value.bytes[0]) << 8 | UInt16(value.bytes[1]))
            return Double(raw) / 256
        default:
            return nil
        }
    }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: Self.structSize)
        var outputSize = Self.structSize
        let result = input.withUnsafeBytes { inPtr in
            output.withUnsafeMutableBytes { outPtr in
                IOConnectCallStructMethod(connection, Self.selector, inPtr.baseAddress, Self.structSize, outPtr.baseAddress, &outputSize)
            }
        }
        return result == kIOReturnSuccess ? output : nil
    }

    static func fourCC(_ key: String) -> UInt32 {
        key.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private static func put32(_ buffer: inout [UInt8], _ offset: Int, _ value: UInt32) {
        withUnsafeBytes(of: value) { p in for i in 0..<4 { buffer[offset + i] = p[i] } }
    }

    private static func get32(_ buffer: [UInt8], _ offset: Int) -> UInt32 {
        var value: UInt32 = 0
        withUnsafeMutableBytes(of: &value) { p in for i in 0..<4 { p[i] = buffer[offset + i] } }
        return value
    }
}
