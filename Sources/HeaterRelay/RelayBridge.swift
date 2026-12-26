import Foundation
import HeaterKit
import HeaterProtocol
import Observation

/// Runs on the phone at the heater. Publishes the heater's status to the
/// relay and carries out the commands a remote phone is allowed to send.
///
/// The only things it will ever do on a remote phone's behalf are stop the
/// heater and change the target. Both go through `HeaterStore`, so its checks
/// still apply.
@MainActor
@Observable
public final class RelayBridge {
    public enum State: Equatable, Sendable {
        case stopped
        case starting
        case running
        /// The relay cannot be reached or is refusing us; still retrying.
        case failing(String)
    }

    public private(set) var state: State = .stopped
    public private(set) var lastPublished: Date?
    /// The warning currently being sent to the remote phone, if any.
    public private(set) var activeWarning: RemoteWarning?

    /// How long the heater may go without answering before the remote phone
    /// is warned, in seconds. Nil turns the warning off.
    public var silenceThreshold: TimeInterval? {
        get { watch.threshold }
        set { watch.threshold = newValue }
    }

    @ObservationIgnored private let store: HeaterStore
    @ObservationIgnored private let api: any RelayAPI
    @ObservationIgnored private let cipher: RelayCipher
    @ObservationIgnored private let publishInterval: Duration
    @ObservationIgnored private let retryDelay: Duration
    @ObservationIgnored private let now: @Sendable () -> Date

    @ObservationIgnored private var gate = RemoteCommandGate()
    @ObservationIgnored private var watch: SilenceWatch
    @ObservationIgnored private var lastResult: RemoteCommandResult?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    public init(store: HeaterStore, api: any RelayAPI, key: Data,
                silenceThreshold: TimeInterval? = nil,
                publishInterval: Duration = .seconds(5), retryDelay: Duration = .seconds(5),
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.watch = SilenceWatch(threshold: silenceThreshold, startedAt: now())
        self.store = store
        self.api = api
        self.cipher = RelayCipher(key: key)
        self.publishInterval = publishInterval
        self.retryDelay = retryDelay
        self.now = now
    }

    public func start() {
        guard tasks.isEmpty else { return }
        state = .starting
        tasks = [
            Task { [weak self] in await self?.publishLoop() },
            Task { [weak self] in await self?.commandLoop() },
        ]
    }

    public func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
        state = .stopped
        activeWarning = nil
    }

    private var isRunning: Bool { !tasks.isEmpty && !Task.isCancelled }

    private func publishLoop() async {
        while isRunning {
            await publish()
            try? await Task.sleep(for: publishInterval)
        }
    }

    private func publish() async {
        // `lastKnown` is the heater's most recent answer on any connection,
        // so this keeps counting through Bluetooth drops and reconnects.
        let warning = watch.warning(lastResponse: store.lastKnown?.date, now: now())
        if warning != activeWarning { activeWarning = warning }
        let report = RemoteReport(
            sentAt: now(),
            heaterConnected: store.confirmed != nil,
            status: (store.lastKnown?.status).map(StatusPayload.init),
            statusDate: store.lastKnown?.date,
            lastResult: lastResult,
            warning: warning)
        do {
            try await api.putStatus(try cipher.seal(report, as: .status))
            guard isRunning else { return }
            lastPublished = now()
            state = .running
        } catch let error as RelayError {
            if isRunning { state = .failing(error.message) }
        } catch {
            if isRunning { state = .failing("The report could not be prepared.") }
        }
    }

    private func commandLoop() async {
        var cursor: Int64 = 0
        while isRunning {
            do {
                let queued = try await api.getCommands(after: cursor, wait: 25)
                for item in queued where isRunning {
                    cursor = max(cursor, item.id)
                    await handle(item.blob)
                }
            } catch {
                if isRunning { state = .failing(error.message) }
                try? await Task.sleep(for: retryDelay)
            }
        }
    }

    private func handle(_ blob: String) async {
        // Anything that does not decrypt, or is not one of the two permitted
        // actions, is not from our remote phone. Ignore it without a trace.
        guard let command = try? cipher.open(RemoteCommand.self, from: blob, as: .command) else { return }

        switch gate.admit(command, now: now()) {
        case .alreadySeen:
            return
        case .tooOld:
            lastResult = RemoteCommandResult(
                id: command.id, accepted: false,
                message: "The request arrived too late to act on. Check both phones show the right time.")
        case nil:
            lastResult = await carryOut(command)
        }
        await publish()
    }

    private func carryOut(_ command: RemoteCommand) async -> RemoteCommandResult {
        do {
            switch command.action {
            case .stop:
                try await store.setPower(false)
            case .setTarget(let value):
                try await store.setTarget(value)
            }
            return RemoteCommandResult(id: command.id, accepted: true)
        } catch {
            return RemoteCommandResult(id: command.id, accepted: false, message: Self.describe(error))
        }
    }

    private static func describe(_ error: HeaterError) -> String {
        switch error {
        case .notConnected, .transport:
            "The phone at the heater has lost its Bluetooth connection to it."
        case .noReply:
            "The heater did not confirm the request. It may or may not have taken effect."
        case .unreadableReply:
            "The heater's reply could not be understood."
        case .targetOutOfRange(let allowed):
            "That value is outside the heater's range (\(allowed.lowerBound)–\(allowed.upperBound))."
        case .modeNotConfirmed:
            "The heater has not reported which mode it is in."
        case .faultPresent(let code):
            "The heater reports fault \(code)."
        }
    }
}
