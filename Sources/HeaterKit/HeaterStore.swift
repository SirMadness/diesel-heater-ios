import Foundation
import HeaterProtocol
import Observation

public enum HeaterError: Error, Equatable, Sendable {
    case notConnected
    /// The heater did not answer in time. The command may or may not have
    /// taken effect.
    case noReply
    /// A reply arrived but could not be understood.
    case unreadableReply
    /// Start refused: the heater reports a fault.
    case faultPresent(code: Int)
    case targetOutOfRange(allowed: ClosedRange<Int>)
    /// The heater has not reported a mode that a target can be set for.
    case modeNotConfirmed
    case transport(TransportError)
}

/// The app's view of one heater: connection, confirmed status, and commands.
///
/// Two safety rules are enforced here rather than in the UI:
///
/// 1. A start command is sent only straight after the heater has answered a
///    status request, and never while it reports a fault.
/// 2. `confirmed` only ever holds what the heater itself reported. It is
///    cleared when the link drops, and nothing is written to it on the
///    assumption that a command worked. `lastKnown` keeps the previous report
///    for display as history.
@MainActor
@Observable
public final class HeaterStore {
    public struct Configuration: Sendable {
        /// Time between status requests. Nil disables automatic polling; the
        /// owner then calls `refresh()` itself (used by tests).
        public var pollInterval: Duration? = .seconds(2)
        public var replyTimeout: Duration = .seconds(3)
        /// Unanswered status requests in a row before the link is treated as dead.
        public var maxMissedPolls = 3
        /// Waits between reconnect attempts; the last value repeats.
        public var reconnectDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(5), .seconds(10), .seconds(30)]

        public init() {}
    }

    public enum Connection: Equatable, Sendable {
        case disconnected
        case connecting
        case connected
        case reconnecting(attempt: Int)
        /// Gave up; retrying cannot help until the user changes something.
        case failed(TransportError)
    }

    public struct Snapshot: Equatable, Sendable {
        public let status: HeaterStatus
        public let date: Date
    }

    public struct Failure: Equatable, Sendable {
        public let command: Command
        public let error: HeaterError
    }

    public private(set) var connection: Connection = .disconnected
    /// The heater's latest report on the current connection; nil when not connected.
    public private(set) var confirmed: Snapshot?
    /// The most recent report from any connection. May be long out of date.
    public private(set) var lastKnown: Snapshot?
    /// The user command being sent right now, if any.
    public private(set) var activeCommand: Command?
    /// The most recent user command that failed; cleared by the next success.
    public private(set) var lastFailure: Failure?
    /// Why the last connection attempt failed, while still retrying.
    public private(set) var lastConnectionError: TransportError?

    public var status: HeaterStatus? { confirmed?.status }

    @ObservationIgnored public var pin: PIN
    @ObservationIgnored public var configuration: Configuration

    @ObservationIgnored private let transport: any HeaterTransport
    @ObservationIgnored private let codec: any StatusCodec
    @ObservationIgnored private let now: @Sendable () -> Date

    @ObservationIgnored private var assembler = FrameAssembler()
    @ObservationIgnored private var pending: (id: Int, continuation: CheckedContinuation<RawFrame, any Error>)?
    @ObservationIgnored private var exchangeCounter = 0
    @ObservationIgnored private var exchangeTail: Task<Void, Never>?

    @ObservationIgnored private var wantsConnection = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var connectionTask: Task<Void, Never>?
    @ObservationIgnored private var linkLost = false
    @ObservationIgnored private var missedPolls = 0
    @ObservationIgnored private var linkLossWaiter: CheckedContinuation<Void, Never>?

    public init(transport: any HeaterTransport,
                codec: any StatusCodec = AutoStatusCodec(),
                pin: PIN = .factoryDefault,
                configuration: Configuration = Configuration(),
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.transport = transport
        self.codec = codec
        self.pin = pin
        self.configuration = configuration
        self.now = now
        transport.onEvent = { [weak self] event in self?.handle(event) }
    }

    // MARK: - Connection

    /// Connects and keeps the connection up, reconnecting after drops, until
    /// `disconnect()` is called.
    public func connect() {
        guard !wantsConnection else { return }
        wantsConnection = true
        generation += 1
        let generation = generation
        connectionTask = Task { [weak self] in
            await self?.runConnection(generation: generation)
        }
    }

    public func disconnect() {
        wantsConnection = false
        generation += 1
        connectionTask?.cancel()
        connectionTask = nil
        transport.disconnect()
        markLinkLost()
        connection = .disconnected
        lastConnectionError = nil
    }

    private func isCurrent(_ generation: Int) -> Bool {
        wantsConnection && generation == self.generation && !Task.isCancelled
    }

    private func runConnection(generation: Int) async {
        var attempt = 0
        while isCurrent(generation) {
            connection = attempt == 0 ? .connecting : .reconnecting(attempt: attempt)
            do {
                try await transport.connect()
                guard isCurrent(generation) else { return }
                linkLost = false
                missedPolls = 0
                lastConnectionError = nil
                connection = .connected
                attempt = 0
                await pollUntilLinkLost(generation: generation)
            } catch {
                guard isCurrent(generation) else { return }
                if error.isPermanent {
                    wantsConnection = false
                    connection = .failed(error)
                    return
                }
                lastConnectionError = error
            }
            guard isCurrent(generation) else { return }
            attempt += 1
            connection = .reconnecting(attempt: attempt)
            let delays = configuration.reconnectDelays
            if let delay = delays.isEmpty ? nil : delays[min(attempt - 1, delays.count - 1)] {
                try? await Task.sleep(for: delay)
            }
        }
    }

    private func pollUntilLinkLost(generation: Int) async {
        while isCurrent(generation), !linkLost {
            do {
                _ = try await exchange(.requestStatus)
                missedPolls = 0
            } catch {
                missedPolls += 1
                if missedPolls >= configuration.maxMissedPolls {
                    transport.disconnect()
                    markLinkLost()
                }
            }
            guard isCurrent(generation), !linkLost else { break }
            if let interval = configuration.pollInterval {
                try? await Task.sleep(for: interval)
            } else {
                await waitForLinkLoss()
            }
        }
    }

    private func waitForLinkLoss() async {
        guard !linkLost else { return }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if linkLost || Task.isCancelled {
                    continuation.resume()
                } else {
                    linkLossWaiter = continuation
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resumeLinkLossWaiter() }
        }
    }

    private func resumeLinkLossWaiter() {
        linkLossWaiter?.resume()
        linkLossWaiter = nil
    }

    /// The link is gone: nothing the heater said earlier is current any more.
    private func markLinkLost() {
        linkLost = true
        confirmed = nil
        failPending(with: HeaterError.notConnected)
        resumeLinkLossWaiter()
    }

    // MARK: - Commands

    /// Asks the heater for its status now.
    @discardableResult
    public func refresh() async throws(HeaterError) -> HeaterStatus {
        do {
            return try await exchange(.requestStatus)
        } catch {
            throw Self.heaterError(from: error)
        }
    }

    /// Starts or stops the heater.
    ///
    /// Starting first asks the heater for its status, and goes ahead only if
    /// it answers and reports no fault. If it is already on, nothing is sent.
    public func setPower(_ on: Bool) async throws(HeaterError) {
        guard on else {
            try await run(.setPower(false))
            return
        }
        try await perform(.setPower(true)) { () throws(HeaterError) in
            let current = try await self.refresh()
            guard !current.hasFault else {
                throw .faultPresent(code: current.errorCode)
            }
            guard !current.isOn else { return }
            _ = try await self.exchangeMapped(.setPower(true))
        }
    }

    public func setMode(_ mode: ControlMode) async throws(HeaterError) {
        try await run(.setMode(mode))
    }

    /// Sets the power level (in level mode) or the target temperature in the
    /// heater's unit
    /// (in thermostat mode), according to the mode the heater last reported.
    public func setTarget(_ value: Int) async throws(HeaterError) {
        let command = Command.setTarget(UInt8(clamping: value))
        try await perform(command) { () throws(HeaterError) in
            guard let status = self.status, let mode = status.mode.controlMode else {
                throw self.connection == .connected ? .modeNotConfirmed : .notConnected
            }
            let allowed = mode == .level ? Limits.level : Limits.temperature(in: status.targetUnit)
            guard allowed.contains(value) else {
                throw .targetOutOfRange(allowed: allowed)
            }
            _ = try await self.exchangeMapped(command)
        }
    }

    /// Clears the record of the last failed command.
    public func dismissFailure() {
        lastFailure = nil
    }

    private func run(_ command: Command) async throws(HeaterError) {
        try await perform(command) { () throws(HeaterError) in
            _ = try await self.exchangeMapped(command)
        }
    }

    /// Runs a user command, tracking it in `activeCommand` and `lastFailure`.
    private func perform(_ command: Command,
                         _ body: () async throws(HeaterError) -> Void) async throws(HeaterError) {
        activeCommand = command
        defer { activeCommand = nil }
        do {
            try await body()
            lastFailure = nil
        } catch {
            lastFailure = Failure(command: command, error: error)
            throw error
        }
    }

    private func exchangeMapped(_ command: Command) async throws(HeaterError) -> HeaterStatus {
        do {
            return try await exchange(command)
        } catch {
            throw Self.heaterError(from: error)
        }
    }

    private static func heaterError(from error: any Error) -> HeaterError {
        switch error {
        case let error as HeaterError: error
        case let error as TransportError: .transport(error)
        case is StatusDecodingError: .unreadableReply
        default: .notConnected
        }
    }

    // MARK: - Request / response

    /// Sends one command and waits for the status frame that answers it.
    /// Exchanges run one at a time, in the order they were requested.
    private func exchange(_ command: Command) async throws -> HeaterStatus {
        let previous = exchangeTail
        let task = Task { [weak self] () throws -> HeaterStatus in
            await previous?.value
            guard let self else { throw HeaterError.notConnected }
            return try await self.performExchange(command)
        }
        exchangeTail = Task { _ = await task.result }
        return try await task.value
    }

    private func performExchange(_ command: Command) async throws -> HeaterStatus {
        guard connection == .connected, !linkLost else { throw HeaterError.notConnected }
        assembler.reset()
        exchangeCounter += 1
        let id = exchangeCounter
        let timeout = configuration.replyTimeout

        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.failPending(id: id, with: HeaterError.noReply)
        }
        defer { timeoutTask.cancel() }

        let frame = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<RawFrame, any Error>) in
            pending = (id, continuation)
            do {
                try transport.send(command.frame(pin: pin))
            } catch {
                pending = nil
                continuation.resume(throwing: error)
            }
        }
        let status = try codec.decode(frame)
        accept(status)
        return status
    }

    private func failPending(id: Int? = nil, with error: any Error) {
        guard let current = pending, id == nil || id == current.id else { return }
        pending = nil
        current.continuation.resume(throwing: error)
    }

    private func handle(_ event: TransportEvent) {
        switch event {
        case .received(let bytes):
            guard let frame = assembler.append(bytes) else { return }
            if let current = pending {
                pending = nil
                current.continuation.resume(returning: frame)
            } else if connection == .connected, let status = try? codec.decode(frame) {
                // Status nobody asked for. Not expected per the draft spec,
                // but it is still the heater's own report, so take it.
                accept(status)
            }
        case .disconnected:
            markLinkLost()
        }
    }

    private func accept(_ status: HeaterStatus) {
        let snapshot = Snapshot(status: status, date: now())
        confirmed = snapshot
        lastKnown = snapshot
    }
}
