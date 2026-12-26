import Foundation
import HeaterKit
import HeaterProtocol
import Observation

/// Runs on the remote phone. Shows what the phone at the heater last
/// reported, and can ask it to stop the heater or change the target.
///
/// A report counts as live only briefly. Once reports stop arriving, `isLive`
/// goes false and the status must be presented as old, not as current.
@MainActor
@Observable
public final class RemoteHeater {
    public enum Link: Equatable, Sendable {
        case connecting
        case ok
        case failing(String)
    }

    public struct Configuration: Sendable {
        /// How long after the last report the status still counts as live.
        public var liveWindow: TimeInterval = 20
        /// How long to wait for the phone at the heater to answer a command.
        public var commandTimeout: Duration = .seconds(15)
        public var retryDelay: Duration = .seconds(3)
        public var tick: Duration = .seconds(1)
        public var longPollSeconds = 25
        public init() {}
    }

    public private(set) var link: Link = .connecting
    public private(set) var report: RemoteReport?
    /// True while reports are arriving and recent.
    public private(set) var isLive = false
    /// The command sent and not yet answered.
    public private(set) var pending: RemoteCommand?
    public private(set) var lastFailure: String?

    /// The warning in the latest report, if the phone at the heater is raising one.
    public var warning: RemoteWarning? { report?.warning }

    /// Called once each time a warning begins (not on every report that repeats it).
    @ObservationIgnored public var onWarning: (@MainActor (RemoteWarning) -> Void)?

    /// The heater's status, only while reports are live and the heater is
    /// answering the phone beside it.
    public var liveStatus: HeaterStatus? {
        guard isLive, let report, report.heaterConnected else { return nil }
        return report.status?.status
    }

    @ObservationIgnored private let api: any RelayAPI
    @ObservationIgnored private let cipher: RelayCipher
    @ObservationIgnored private let configuration: Configuration
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var receivedAt: Date?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    public init(api: any RelayAPI, key: Data, configuration: Configuration = Configuration(),
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.api = api
        self.cipher = RelayCipher(key: key)
        self.configuration = configuration
        self.now = now
    }

    public func start() {
        guard tasks.isEmpty else { return }
        tasks = [
            Task { [weak self] in await self?.statusLoop() },
            Task { [weak self] in await self?.tickLoop() },
        ]
    }

    public func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        isLive = false
        pending = nil
    }

    private var isRunning: Bool { !tasks.isEmpty && !Task.isCancelled }

    // MARK: - Commands

    public func stopHeater() async {
        await send(.stop)
    }

    public func setTarget(_ value: Int) async {
        await send(.setTarget(value))
    }

    public func dismissFailure() {
        lastFailure = nil
    }

    private func send(_ action: RemoteCommand.Action) async {
        guard pending == nil else { return }
        guard isLive else {
            lastFailure = "Not sent: there is no live contact with the phone at the heater."
            return
        }
        let command = RemoteCommand(issuedAt: now(), action: action)
        pending = command
        lastFailure = nil
        do {
            try await api.postCommand(try cipher.seal(command, as: .command))
        } catch {
            pending = nil
            lastFailure = "Not sent. " + ((error as? RelayError)?.message ?? "The request could not be prepared.")
            return
        }
        let timeout = configuration.commandTimeout
        Task { [weak self] in
            try? await Task.sleep(for: timeout)
            self?.expire(command)
        }
    }

    private func expire(_ command: RemoteCommand) {
        guard pending?.id == command.id else { return }
        pending = nil
        lastFailure = "The phone at the heater did not confirm the request. It may or may not have taken effect; the state shown is what was last reported."
    }

    // MARK: - Reports

    private func statusLoop() async {
        var cursor: Int64 = 0
        while isRunning {
            do {
                let update = try await api.getStatus(after: cursor, wait: configuration.longPollSeconds)
                guard isRunning else { return }
                link = .ok
                if let update {
                    cursor = update.version
                    accept(update.blob)
                }
            } catch {
                guard isRunning else { return }
                link = .failing(error.message)
                try? await Task.sleep(for: configuration.retryDelay)
            }
        }
    }

    private func accept(_ blob: String) {
        guard let incoming = try? cipher.open(RemoteReport.self, from: blob, as: .status) else { return }
        // Never go backwards: an older report must not replace a newer one.
        if let current = report, incoming.sentAt <= current.sentAt { return }
        let previous = report?.warning
        report = incoming
        receivedAt = now()
        refreshLiveness()

        if let warning = incoming.warning,
           previous?.kind != warning.kind || previous?.since != warning.since {
            onWarning?(warning)
        }

        if let result = incoming.lastResult, result.id == pending?.id {
            pending = nil
            lastFailure = result.accepted ? nil : (result.message ?? "The request was refused.")
        }
    }

    private func tickLoop() async {
        while isRunning {
            refreshLiveness()
            try? await Task.sleep(for: configuration.tick)
        }
    }

    /// Live means: a report arrived here recently, and the far phone stamped
    /// it recently too. The second check stops an old report that was sitting
    /// in the relay from looking current when this phone first connects.
    private func refreshLiveness() {
        guard let report, let receivedAt else {
            isLive = false
            return
        }
        let window = configuration.liveWindow
        let sinceReceived = now().timeIntervalSince(receivedAt)
        let sinceSent = now().timeIntervalSince(report.sentAt)
        isLive = sinceReceived <= window && sinceSent <= window && sinceSent >= -window
    }
}
