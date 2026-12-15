import Foundation
import IOKit

// Usage: sensors <seconds> [interval]
// Prints one JSON line per sample: the time, the Mac's two power sensors (adapter power in and battery
// power, in watts), and macOS's slower copy of the same figures in the battery's registry entry (milliwatts).
// It shares no code with the app, so the app's figures can be checked against it. It only reads.
let arguments = CommandLine.arguments
guard arguments.count >= 2, let seconds = Double(arguments[1]) else {
    print("usage: sensors <seconds> [interval]")
    exit(64)
}
let interval = arguments.count >= 3 ? Double(arguments[2]) ?? 0.1 : 0.1

var connection: io_connect_t = 0
let smc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
guard smc != 0, IOServiceOpen(smc, mach_task_self_, 0, &connection) == kIOReturnSuccess else {
    print("{\"error\": \"cannot open the sensor controller\"}")
    exit(1)
}

/// One call to the controller: an 80-byte block in, an 80-byte block out.
func call(_ block: [UInt8]) -> [UInt8]? {
    var out = [UInt8](repeating: 0, count: 80)
    var size = 80
    let result = block.withUnsafeBytes { input in
        out.withUnsafeMutableBytes { output in
            IOConnectCallStructMethod(connection, 2, input.baseAddress, 80, output.baseAddress, &size)
        }
    }
    return result == kIOReturnSuccess ? out : nil
}

/// Reads a sensor whose value is a 32-bit float. Byte 42 is the command (9 asks for the size and type,
/// 5 for the bytes), byte 40 the result code, bytes 28 to 31 the size, and the value starts at byte 48.
func sensor(_ key: String) -> Double? {
    var block = [UInt8](repeating: 0, count: 80)
    let code = Array(key.utf8)
    guard code.count == 4 else { return nil }
    for i in 0..<4 { block[i] = code[3 - i] }
    block[42] = 9
    guard let info = call(block), info[40] == 0, info[28] == 4,
          info[32...35].reversed().elementsEqual(Array("flt ".utf8)) else { return nil }
    block[28] = 4
    block[42] = 5
    guard let out = call(block), out[40] == 0 else { return nil }
    return Double(out[48...51].withUnsafeBytes { $0.loadUnaligned(as: Float32.self) })
}

let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))

func registry() -> [String: Int64] {
    guard battery != 0,
          let value = IORegistryEntryCreateCFProperty(battery, "PowerTelemetryData" as CFString, kCFAllocatorDefault, 0)?
              .takeRetainedValue() as? [String: Any] else { return [:] }
    var result: [String: Int64] = [:]
    for key in ["SystemPowerIn", "SystemLoad", "BatteryPower"] {
        // macOS stores a negative battery power as a wrapped unsigned number; as a signed one it reads right.
        if let number = value[key] as? NSNumber { result[key] = number.int64Value }
    }
    return result
}

setvbuf(stdout, nil, _IOLBF, 0)
let end = Date().addingTimeInterval(seconds)
while Date() < end {
    var line: [String: Any] = ["t": Date().timeIntervalSince1970]
    if let adapter = sensor("PDTR") { line["adapterSensorW"] = adapter }
    if let power = sensor("SBAP") { line["batterySensorW"] = power }
    let copy = registry()
    line["registryInMW"] = copy["SystemPowerIn"]
    line["registryLoadMW"] = copy["SystemLoad"]
    line["registryBatteryMW"] = copy["BatteryPower"]
    if let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) {
        print(String(decoding: data, as: UTF8.self))
    }
    Thread.sleep(forTimeInterval: interval)
}
IOServiceClose(connection)
