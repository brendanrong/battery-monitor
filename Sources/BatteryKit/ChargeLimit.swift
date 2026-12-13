import Foundation
import ObjectiveC

public enum ChargeLimitError: Error, Equatable, LocalizedError {
    case unsupported
    case invalidValue(Int, allowed: [Int])
    case backend(String)
    case notApplied(expected: Int, actual: Int)

    public var errorDescription: String? {
        switch self {
        case .unsupported:
            return "This Mac does not offer a charge limit."
        case let .invalidValue(value, allowed):
            return "\(value)% is not a limit macOS offers. Choose one of \(allowed.map(String.init).joined(separator: ", "))."
        case let .backend(message):
            return message
        case let .notApplied(expected, actual):
            return "macOS kept the limit at \(actual)% instead of \(expected)%."
        }
    }
}

public struct ChargeLimitState: Equatable, Sendable, Codable {
    public var supported: Bool
    /// 100 means no limit.
    public var limit: Int
    public var options: [Int]

    public init(supported: Bool, limit: Int, options: [Int]) {
        self.supported = supported
        self.limit = limit
        self.options = options
    }

    public var isLimited: Bool { supported && limit < 100 }
}

/// The thing that actually holds the limit. macOS in the app, a fake in tests.
public protocol ChargeLimitBackend: AnyObject {
    func isSupported() -> Bool
    func availableLimits() throws -> [Int]
    /// 100 when the limit is off.
    func currentLimit() throws -> Int
    func setLimit(_ percent: Int) throws
    func disable() throws
}

/// Validates a requested limit against what the backend offers, applies it and confirms it took.
public struct ChargeLimitController: @unchecked Sendable {
    private let backend: ChargeLimitBackend

    public init(backend: ChargeLimitBackend) {
        self.backend = backend
    }

    public func state() throws -> ChargeLimitState {
        guard backend.isSupported() else {
            return ChargeLimitState(supported: false, limit: 100, options: [])
        }
        var options = try backend.availableLimits().sorted()
        if !options.contains(100) { options.append(100) }
        return ChargeLimitState(supported: true, limit: try backend.currentLimit(), options: options)
    }

    public func apply(_ percent: Int) throws {
        let current = try state()
        guard current.supported else { throw ChargeLimitError.unsupported }
        guard current.options.contains(percent) else {
            throw ChargeLimitError.invalidValue(percent, allowed: current.options)
        }
        if percent >= 100 {
            try backend.disable()
        } else {
            try backend.setLimit(percent)
        }
        let actual = try backend.currentLimit()
        guard actual == percent else {
            throw ChargeLimitError.notApplied(expected: percent, actual: actual)
        }
    }
}

/// Drives the charge limit built into macOS, the same setting as System Settings > Battery > Charging.
/// macOS enforces it in firmware, so it holds while the Mac sleeps and needs no admin rights.
/// It goes through the private PowerUI framework, so a macOS update can break it. Every call fails safe.
public final class PowerUIChargeLimitBackend: ChargeLimitBackend {
    private static let frameworkPath = "/System/Library/PrivateFrameworks/PowerUI.framework/Versions/A/PowerUI"
    private let lock = NSLock()
    private var client: AnyObject?
    private let clientName: String

    private typealias InitFn = @convention(c) (AnyObject, Selector, NSString) -> AnyObject?
    private typealias BoolFn = @convention(c) (AnyObject, Selector) -> Bool
    private typealias ByteErrorFn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>) -> UInt8
    private typealias WordErrorFn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>) -> UInt64
    private typealias ObjectErrorFn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>) -> AnyObject?
    private typealias BoolErrorFn = @convention(c) (AnyObject, Selector, AutoreleasingUnsafeMutablePointer<NSError?>) -> Bool
    private typealias SetFn = @convention(c) (AnyObject, Selector, UInt8, AutoreleasingUnsafeMutablePointer<NSError?>) -> Bool

    public init(clientName: String = "battery-monitor") {
        self.clientName = clientName
    }

    public func isSupported() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let client = try? connect(),
              let (fn, sel) = method(client, "isMCLSupported", as: BoolFn.self),
              method(client, "setMCLLimit:error:", as: SetFn.self) != nil,
              method(client, "disableMCL:", as: BoolErrorFn.self) != nil
        else { return false }
        return fn(client, sel)
    }

    public func availableLimits() throws -> [Int] {
        lock.lock(); defer { lock.unlock() }
        let client = try connect()
        guard let (fn, sel) = method(client, "availableChargeLimitsWithError:", as: ObjectErrorFn.self) else {
            throw ChargeLimitError.unsupported
        }
        var error: NSError?
        let result = fn(client, sel, &error)
        if let error { throw ChargeLimitError.backend(error.localizedDescription) }
        let numbers = (result as? [NSNumber]) ?? []
        return numbers.map(\.intValue).filter { (1...100).contains($0) }
    }

    public func currentLimit() throws -> Int {
        lock.lock(); defer { lock.unlock() }
        let client = try connect()
        guard let (enabledFn, enabledSel) = method(client, "isMCLCurrentlyEnabled:", as: WordErrorFn.self),
              let (limitFn, limitSel) = method(client, "getMCLLimitWithError:", as: ByteErrorFn.self)
        else { throw ChargeLimitError.unsupported }
        var error: NSError?
        let enabled = enabledFn(client, enabledSel, &error)
        if let error { throw ChargeLimitError.backend(error.localizedDescription) }
        guard enabled != 0 else { return 100 }
        let limit = Int(limitFn(client, limitSel, &error))
        if let error { throw ChargeLimitError.backend(error.localizedDescription) }
        return (1...100).contains(limit) ? limit : 100
    }

    public func setLimit(_ percent: Int) throws {
        guard (1...100).contains(percent) else { throw ChargeLimitError.invalidValue(percent, allowed: []) }
        lock.lock(); defer { lock.unlock() }
        let client = try connect()
        guard let (fn, sel) = method(client, "setMCLLimit:error:", as: SetFn.self) else {
            throw ChargeLimitError.unsupported
        }
        var error: NSError?
        let ok = fn(client, sel, UInt8(percent), &error)
        if let error { throw ChargeLimitError.backend(error.localizedDescription) }
        if !ok { throw ChargeLimitError.backend("macOS refused the charge limit.") }
    }

    public func disable() throws {
        lock.lock(); defer { lock.unlock() }
        let client = try connect()
        guard let (fn, sel) = method(client, "disableMCL:", as: BoolErrorFn.self) else {
            throw ChargeLimitError.unsupported
        }
        var error: NSError?
        let ok = fn(client, sel, &error)
        if let error { throw ChargeLimitError.backend(error.localizedDescription) }
        if !ok { throw ChargeLimitError.backend("macOS refused to turn the charge limit off.") }
    }

    private func connect() throws -> AnyObject {
        if let client { return client }
        guard dlopen(Self.frameworkPath, RTLD_NOW) != nil,
              let cls = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type,
              let allocated = cls.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
              let (initFn, initSel) = method(allocated, "initWithClientName:", as: InitFn.self),
              let created = initFn(allocated, initSel, clientName as NSString)
        else { throw ChargeLimitError.unsupported }
        client = created
        return created
    }

    private func method<T>(_ object: AnyObject, _ name: String, as _: T.Type) -> (T, Selector)? {
        let selector = NSSelectorFromString(name)
        guard let cls = object_getClass(object), let method = class_getInstanceMethod(cls, selector) else { return nil }
        return (unsafeBitCast(method_getImplementation(method), to: T.self), selector)
    }
}
