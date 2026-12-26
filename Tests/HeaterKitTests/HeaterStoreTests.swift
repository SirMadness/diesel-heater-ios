import Foundation
import HeaterProtocol
import Testing
@testable import HeaterKit

@MainActor
private func makeStore(poll: Duration? = nil,
                       heater: SimulatedHeater = SimulatedHeater()) -> (HeaterStore, MockTransport) {
    let transport = MockTransport(heater: heater)
    var configuration = HeaterStore.Configuration()
    configuration.pollInterval = poll
    configuration.replyTimeout = .milliseconds(100)
    configuration.reconnectDelays = [.milliseconds(10)]
    return (HeaterStore(transport: transport, configuration: configuration), transport)
}

@MainActor
private func waitUntil(timeout: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now > deadline { return false }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return true
}

/// Connects and waits for the first status report.
@MainActor
private func connected(poll: Duration? = nil,
                       heater: SimulatedHeater = SimulatedHeater()) async -> (HeaterStore, MockTransport) {
    let (store, transport) = makeStore(poll: poll, heater: heater)
    store.connect()
    #expect(await waitUntil { store.confirmed != nil })
    return (store, transport)
}

private let statusRequest = Command.requestStatus.frame(pin: .factoryDefault)
private let powerOn = Command.setPower(true).frame(pin: .factoryDefault)

@MainActor
@Suite struct HeaterStoreTests {
    @Test func connectingFetchesStatus() async {
        let (store, transport) = await connected()
        #expect(store.connection == .connected)
        #expect(store.status?.isOn == false)
        #expect(store.status?.step == .standby)
        #expect(store.lastKnown == store.confirmed)
        #expect(transport.sentFrames == [statusRequest])
    }

    @Test func startAsksForStatusImmediatelyBeforePowerOn() async throws {
        let (store, transport) = await connected()
        try await store.setPower(true)
        #expect(transport.sentFrames.suffix(2) == [statusRequest, powerOn])
        #expect(store.status?.isOn == true)
        #expect(store.status?.step == .selfTest)
        #expect(store.lastFailure == nil)
    }

    @Test func startupRunsThroughToRunning() async throws {
        let (store, _) = await connected(heater: SimulatedHeater(requestsPerPhase: 2))
        try await store.setPower(true)
        var steps: [RunningStep] = []
        for _ in 0..<4 { steps.append(try await store.refresh().step) }
        #expect(steps == [.selfTest, .ignition, .ignition, .running])
    }

    @Test func startIsRefusedWhileHeaterReportsFault() async {
        let (store, transport) = await connected()
        transport.heater.injectFault(code: 3)
        await #expect(throws: HeaterError.faultPresent(code: 3)) {
            try await store.setPower(true)
        }
        #expect(!transport.sentFrames.contains(powerOn))
        #expect(store.lastFailure == .init(command: .setPower(true), error: .faultPresent(code: 3)))
    }

    @Test func startIsRefusedWhenStatusCannotBeConfirmed() async {
        let (store, transport) = await connected()
        transport.repliesToDrop = 1
        await #expect(throws: HeaterError.noReply) {
            try await store.setPower(true)
        }
        #expect(!transport.sentFrames.contains(powerOn))
    }

    @Test func startSendsNothingWhenAlreadyOn() async throws {
        let (store, transport) = await connected()
        try await store.setPower(true)
        try await store.setPower(true)
        #expect(transport.sentFrames.filter { $0 == powerOn }.count == 1)
    }

    @Test func unacknowledgedCommandDoesNotChangeConfirmedState() async throws {
        let (store, transport) = await connected()
        try await store.setPower(true)
        transport.repliesToDrop = 1
        await #expect(throws: HeaterError.noReply) {
            try await store.setPower(false)
        }
        // The stop was never confirmed, so the store must still show "on".
        #expect(store.status?.isOn == true)
        #expect(store.lastFailure == .init(command: .setPower(false), error: .noReply))
        #expect(store.activeCommand == nil)

        try await store.setPower(false)
        #expect(store.status?.isOn == false)
        #expect(store.status?.step == .cooldown)
        #expect(store.lastFailure == nil)
    }

    @Test func faultDuringRunIsReported() async throws {
        let (store, transport) = await connected(heater: SimulatedHeater(requestsPerPhase: 1))
        try await store.setPower(true)
        try await store.refresh()
        try await store.refresh()
        #expect(store.status?.step == .running)

        transport.heater.injectFault(code: 6)
        let status = try await store.refresh()
        #expect(status.errorCode == 6)
        #expect(!status.isOn)
    }

    @Test func droppedLinkClearsConfirmedStatusAndReconnects() async {
        let (store, transport) = await connected()
        let before = store.confirmed
        transport.dropLink()
        #expect(store.confirmed == nil)
        #expect(store.lastKnown == before)

        #expect(await waitUntil { store.connection == .connected && store.confirmed != nil })
        #expect(transport.connectCount == 2)
    }

    @Test func commandsFailWhileDisconnected() async {
        let (store, transport) = await connected()
        store.disconnect()
        #expect(store.connection == .disconnected)
        #expect(store.confirmed == nil)
        await #expect(throws: HeaterError.notConnected) {
            try await store.setPower(false)
        }
        await #expect(throws: HeaterError.notConnected) {
            try await store.setTarget(5)
        }
        #expect(transport.sentFrames == [statusRequest])
    }

    @Test func transientConnectFailuresAreRetried() async {
        let (store, transport) = makeStore()
        transport.connectFailuresRemaining = 2
        store.connect()
        #expect(await waitUntil { store.connection == .connected })
        #expect(transport.connectCount == 3)
    }

    @Test func permanentConnectFailureStopsRetrying() async {
        let (store, transport) = makeStore()
        transport.connectError = .unauthorized
        store.connect()
        #expect(await waitUntil { store.connection == .failed(.unauthorized) })
        try? await Task.sleep(for: .milliseconds(50))
        #expect(transport.connectCount == 1)
    }

    @Test func silentHeaterIsTreatedAsLostLinkAndReconnected() async {
        let (store, transport) = await connected(poll: .milliseconds(5))
        transport.repliesToDrop = 3
        #expect(await waitUntil { transport.connectCount == 2 })
        #expect(await waitUntil { store.connection == .connected && store.confirmed != nil })
    }

    @Test func pollingAdvancesStatusOnItsOwn() async throws {
        let (store, _) = await connected(poll: .milliseconds(5), heater: SimulatedHeater(requestsPerPhase: 2))
        try await store.setPower(true)
        #expect(await waitUntil { store.status?.step == .running })
    }

    @Test func wrongPINGetsNoReply() async {
        let (store, _) = await connected()
        store.pin = PIN(4321)!
        await #expect(throws: HeaterError.noReply) {
            try await store.refresh()
        }
    }

    @Test func targetIsValidatedAgainstReportedMode() async throws {
        let (store, transport) = await connected()
        try await store.setTarget(7)
        #expect(store.status?.level == 7)
        await #expect(throws: HeaterError.targetOutOfRange(allowed: 1...10)) {
            try await store.setTarget(11)
        }

        try await store.setMode(.thermostat)
        #expect(store.status?.mode == .thermostat)
        try await store.setTarget(25)
        #expect(store.status?.targetTemperature == 25)
        await #expect(throws: HeaterError.targetOutOfRange(allowed: 8...36)) {
            try await store.setTarget(40)
        }
        #expect(!transport.sentFrames.contains(Command.setTarget(40).frame(pin: .factoryDefault)))
    }

    @Test func replySplitAcrossNotificationsIsUnderstood() async throws {
        let (store, transport) = await connected()
        transport.maxNotificationLength = 7
        try await store.setTarget(4)
        #expect(store.status?.level == 4)
    }

    @Test func unsolicitedStatusIsAccepted() async {
        let (store, transport) = await connected()
        let report = HeaterStatus(isOn: true, step: .running, mode: .level, level: 9)
        transport.onEvent?(.received(DraftPlainAA55Codec().encode(report, echoing: 1)))
        #expect(store.status == report)
    }

    /// Two commands issued together must not overlap on the link: if the
    /// second were sent before the first was answered, one reply would be
    /// lost and that command would fail.
    @Test func commandsIssuedTogetherAreSentOneAtATime() async throws {
        let (store, transport) = await connected()
        transport.replyDelay = .milliseconds(10)
        async let first: Void = store.setTarget(3)
        async let second: Void = store.setTarget(8)
        _ = try await (first, second)

        // Which of the two starts first is up to the scheduler.
        let targets = transport.sentFrames.compactMap { Command.parse($0)?.command }.filter { $0 != .requestStatus }
        #expect(Set(targets.map(\.argument)) == [3, 8])
        #expect(targets.count == 2)
        #expect(store.status?.level == Int(targets[1].argument))
        #expect(store.lastFailure == nil)
    }

    @Test func snapshotCarriesTheTimeItWasReceived() async {
        let fixed = Date(timeIntervalSince1970: 1_000_000)
        let transport = MockTransport()
        var configuration = HeaterStore.Configuration()
        configuration.pollInterval = nil
        let store = HeaterStore(transport: transport, configuration: configuration, now: { fixed })
        store.connect()
        #expect(await waitUntil { store.confirmed != nil })
        #expect(store.confirmed?.date == fixed)
    }
}

@Suite struct SimulatedHeaterTests {
    private let codec = DraftPlainAA55Codec()

    @Test func ignoresFramesWithWrongPINOrBadChecksum() {
        var heater = SimulatedHeater()
        #expect(heater.handle(commandFrame: Command.requestStatus.frame(pin: PIN(1)!), codec: codec) == nil)
        var corrupt = statusRequest
        corrupt[7] ^= 0xFF
        #expect(heater.handle(commandFrame: corrupt, codec: codec) == nil)
    }

    @Test func replyEchoesTheCommandNumber() {
        var heater = SimulatedHeater()
        #expect(heater.handle(commandFrame: powerOn, codec: codec)?[2] == 3)
    }

    @Test func fahrenheitHeaterTakesFahrenheitTargets() throws {
        let codec = AutoStatusCodec()
        var heater = SimulatedHeater()
        heater.status.targetUnit = .fahrenheit
        _ = heater.handle(commandFrame: Command.setMode(.thermostat).frame(pin: .factoryDefault), codec: codec)
        _ = heater.handle(commandFrame: Command.setTarget(66).frame(pin: .factoryDefault), codec: codec)
        #expect(heater.status.targetTemperature == 66)
        // 25 would be a Celsius value; out of range in Fahrenheit, so ignored.
        _ = heater.handle(commandFrame: Command.setTarget(25).frame(pin: .factoryDefault), codec: codec)
        #expect(heater.status.targetTemperature == 66)
    }

    @Test func willNotStartWithFaultPresent() {
        var heater = SimulatedHeater()
        heater.injectFault(code: 2)
        _ = heater.handle(commandFrame: powerOn, codec: codec)
        #expect(!heater.status.isOn)
    }

    @Test func coolsDownThenReturnsToStandby() {
        var heater = SimulatedHeater(requestsPerPhase: 2)
        _ = heater.handle(commandFrame: powerOn, codec: codec)
        _ = heater.handle(commandFrame: Command.setPower(false).frame(pin: .factoryDefault), codec: codec)
        #expect(heater.status.step == .cooldown)
        _ = heater.handle(commandFrame: statusRequest, codec: codec)
        #expect(heater.status.step == .cooldown)
        _ = heater.handle(commandFrame: statusRequest, codec: codec)
        #expect(heater.status.step == .standby)
    }
}
