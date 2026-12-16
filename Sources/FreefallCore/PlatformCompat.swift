import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Portability shims (Windows/Linux core builds)
//
// FreefallCore is pure logic and builds without AppKit, but it still uses a few Darwin-only nuts and
// bolts: `Logger`/`OSAllocatedUnfairLock` from the `os` module, `CGEventFlags` from CoreGraphics, and
// POSIX `kill`/`SIGKILL`. The shims below exist only where those are unavailable, so the core can be
// built and tested on Windows (see docs/WINDOWS.md); on macOS the real types are used unchanged.
// They are deliberately minimal: the Windows app port will replace process/pipe handling wholesale
// (TerminateProcess, ReadFile) rather than grow these stubs.

#if !canImport(os)

/// The privacy marker in log interpolations (`\(value, privacy: .public)`), as in OSLog.
public enum OSLogPrivacy: Sendable {
    case `public`
    case `private`
    case auto
    case sensitive
}

/// A log message. The shim logger discards messages; on Apple platforms OSLog keeps them.
public struct LogMessage: ExpressibleByStringInterpolation, Sendable {
    public var text: String

    public init(stringLiteral value: String) { text = value }

    public init(stringInterpolation interpolation: StringInterpolation) { text = interpolation.text }

    public struct StringInterpolation: StringInterpolationProtocol {
        public var text = ""

        public init(literalCapacity: Int, interpolationCount: Int) {}

        public mutating func appendLiteral(_ literal: String) { text += literal }

        public mutating func appendInterpolation<T>(_ value: T, privacy: OSLogPrivacy) {
            text += String(describing: value)
        }

        public mutating func appendInterpolation<T>(_ value: T) { text += String(describing: value) }
    }
}

/// Stand-in for OSLog's `Logger`: same call shape, messages dropped. Logging on Windows will use
/// ETW/EventLog when the port lands; until then the core stays quiet instead of failing to build.
public struct Logger: Sendable {
    public let subsystem: String
    public let category: String

    public init(subsystem: String, category: String) {
        self.subsystem = subsystem
        self.category = category
    }

    public func trace(_ message: LogMessage) {}
    public func debug(_ message: LogMessage) {}
    public func info(_ message: LogMessage) {}
    public func notice(_ message: LogMessage) {}
    public func warning(_ message: LogMessage) {}
    public func error(_ message: LogMessage) {}
    public func critical(_ message: LogMessage) {}
    public func fault(_ message: LogMessage) {}
}

/// Stand-in for `OSAllocatedUnfairLock`: an NSLock-guarded box with the same `withLock` shape.
public final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private var state: State
    private let lock = NSLock()

    public init(initialState: State) { state = initialState }

    public func withLock<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }

    public func withLockUnchecked<T>(_ body: (inout State) throws -> T) rethrows -> T {
        try withLock(body)
    }
}

#endif

#if !canImport(CoreGraphics)

/// Modifier flags as a value type (same bit values as CGEventFlags) so key-combo logic stays
/// platform-neutral; the Windows actuation layer maps these to SendInput's key states.
public struct CGEventFlags: OptionSet, Sendable {
    public var rawValue: UInt64

    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let maskShift = CGEventFlags(rawValue: 0x0002_0000)
    public static let maskControl = CGEventFlags(rawValue: 0x0004_0000)
    public static let maskAlternate = CGEventFlags(rawValue: 0x0008_0000)
    public static let maskCommand = CGEventFlags(rawValue: 0x0010_0000)
    public static let maskSecondaryFn = CGEventFlags(rawValue: 0x0080_0000)
}

#endif

#if os(Windows) && canImport(FoundationNetworking)

/// Buffering stand-in for `URLSession.AsyncBytes`, which Windows FoundationNetworking does not have
/// (no `URLSession.bytes`). It loads the whole body with `data(for:)` — redirects and the
/// `HTTPRedirectGuard` delegate behave exactly as on macOS — then replays the bytes. That loses
/// streaming latency on Windows until the port implements true delegate-driven streaming
/// (docs/WINDOWS.md milestone 3); correctness (parsing, caps, errors) is unchanged because the
/// transport reads any byte sequence. Labelled here so nobody mistakes it for the real API.
public struct BufferedByteStream: AsyncSequence, Sendable {
    public typealias Element = UInt8
    public typealias Failure = Error

    public let data: Data

    public init(data: Data) { self.data = data }

    public struct Iterator: AsyncIteratorProtocol {
        private var iterator: Data.Iterator

        init(data: Data) { iterator = data.makeIterator() }

        public mutating func next() async -> UInt8? { iterator.next() }
    }

    public func makeAsyncIterator() -> Iterator { Iterator(data: data) }

    /// Lines split on LF (a trailing CR is dropped), mirroring `AsyncBytes.lines` as used by the
    /// OpenCode event stream.
    public var lines: AsyncStream<String> {
        var result: [String] = []
        var current: [UInt8] = []
        for byte in data {
            if byte == 0x0A {
                if current.last == 0x0D { current.removeLast() }
                result.append(String(decoding: current, as: UTF8.self))
                current = []
            } else {
                current.append(byte)
            }
        }
        if !current.isEmpty { result.append(String(decoding: current, as: UTF8.self)) }
        return AsyncStream { continuation in
            for line in result { continuation.yield(line) }
            continuation.finish()
        }
    }
}

extension URLSession {
    /// See `BufferedByteStream`: buffering fallback for the missing Windows streaming API.
    public func bytes(for request: URLRequest,
                      delegate: URLSessionTaskDelegate? = nil) async throws -> (BufferedByteStream, URLResponse) {
        let (data, response) = try await data(for: request, delegate: delegate)
        return (BufferedByteStream(data: data), response)
    }
}

#endif

#if os(Windows)

/// Signal numbers/names for the POSIX-shaped call sites. `kill` is a no-op on Windows: every caller
/// has already called `Process.terminate()` (TerminateProcess), and the hard kill that follows on
/// macOS becomes a TerminateProcess-by-handle in the Windows port (docs/WINDOWS.md).
public let SIGTERM: Int32 = 15
public let SIGKILL: Int32 = 9

public func kill(_ pid: Int32, _ signal: Int32) -> Int32 {
    _ = (pid, signal)
    return 0
}

#endif
