import Foundation
import HeaterKit
import HeaterProtocol
import Testing
@testable import HeaterRelay

/// A relay that lives in memory, with the same behaviour as relay/relay.py.
actor InMemoryRelay: RelayAPI {
    private var status: RelayStatus?
    private var commands: [RelayQueuedCommand] = []
    private var counter: Int64 = 0
    private var failure: RelayError?
    private(set) var postedCommandCount = 0

    func setFailure(_ error: RelayError?) { failure = error }

    private func check() throws(RelayError) {
        if let failure { throw failure }
    }

    func putStatus(_ blob: String) async throws(RelayError) {
        try check()
        counter += 1
        status = RelayStatus(version: counter, blob: blob)
    }

    func getStatus(after: Int64, wait: Int) async throws(RelayError) -> RelayStatus? {
        try check()
        for _ in 0..<10 {
            if let status, status.version > after { return status }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return nil
    }

    func postCommand(_ blob: String) async throws(RelayError) {
        try check()
        counter += 1
        postedCommandCount += 1
        commands.append(RelayQueuedCommand(id: counter, blob: blob))
    }

    func getCommands(after: Int64, wait: Int) async throws(RelayError) -> [RelayQueuedCommand] {
        try check()
        for _ in 0..<10 {
            let found = commands.filter { $0.id > after }
            if !found.isEmpty { return found }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return []
    }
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

private let key = Data((0..<32).map { UInt8($0) })
private let powerOn = Command.setPower(true).frame(pin: .factoryDefault)

/// A simulated heater with a store and a bridge, plus a remote phone, all
/// joined by an in-memory relay.
@MainActor
private struct Rig {
    let relay = InMemoryRelay()
    let transport = MockTransport()
    let store: HeaterStore
    let bridge: RelayBridge
    let remote: RemoteHeater

    init(liveWindow: TimeInterval = 20, silenceThreshold: TimeInterval? = nil) async {
        var storeConfiguration = HeaterStore.Configuration()
        storeConfiguration.pollInterval = .milliseconds(10)
        storeConfiguration.replyTimeout = .milliseconds(200)
        store = HeaterStore(transport: transport, configuration: storeConfiguration)
        bridge = RelayBridge(store: store, api: relay, key: key, silenceThreshold: silenceThreshold,
                             publishInterval: .milliseconds(15), retryDelay: .milliseconds(10))
        var remoteConfiguration = RemoteHeater.Configuration()
        remoteConfiguration.liveWindow = liveWindow
        remoteConfiguration.commandTimeout = .milliseconds(400)
        remoteConfiguration.retryDelay = .milliseconds(10)
        remoteConfiguration.tick = .milliseconds(5)
        remote = RemoteHeater(api: relay, key: key, configuration: remoteConfiguration)

        store.connect()
        bridge.start()
        remote.start()
        let remote = remote
        #expect(await waitUntil { remote.liveStatus != nil })
    }

    func shutDown() {
        remote.stop()
        bridge.stop()
        store.disconnect()
    }
}

@MainActor
@Suite struct RelayEndToEndTests {
    @Test func remotePhoneSeesHeaterStatus() async {
        let rig = await Rig()
        defer { rig.shutDown() }
        #expect(rig.remote.link == .ok)
        #expect(rig.remote.liveStatus?.isOn == false)
        #expect(rig.bridge.state == .running)
    }

    @Test func remotePhoneCanStopTheHeater() async throws {
        let rig = await Rig()
        defer { rig.shutDown() }
        try await rig.store.setPower(true)
        #expect(await waitUntil { rig.remote.liveStatus?.isOn == true })

        await rig.remote.stopHeater()
        #expect(await waitUntil { rig.store.status?.isOn == false })
        #expect(await waitUntil { rig.remote.liveStatus?.isOn == false && rig.remote.pending == nil })
        #expect(rig.remote.lastFailure == nil)
    }

    @Test func remotePhoneCanChangeTheTarget() async {
        let rig = await Rig()
        defer { rig.shutDown() }
        await rig.remote.setTarget(7)
        #expect(await waitUntil { rig.remote.liveStatus?.level == 7 && rig.remote.pending == nil })
        #expect(rig.store.status?.level == 7)
    }

    @Test func refusedCommandIsReportedBack() async {
        let rig = await Rig()
        defer { rig.shutDown() }
        await rig.remote.setTarget(99)
        #expect(await waitUntil { rig.remote.lastFailure != nil })
        #expect(rig.remote.lastFailure?.contains("range") == true)
        #expect(rig.remote.pending == nil)
        #expect(rig.store.status?.level == 1)
    }

    /// Even with the right key, a message asking for a start does nothing.
    @Test(arguments: ["start", "setPower", "on"])
    func forgedStartRequestIsIgnored(kind: String) async throws {
        let rig = await Rig()
        defer { rig.shutDown() }

        struct Forged: Encodable {
            struct Action: Encodable { let kind: String; let value: Int }
            let id = UUID()
            let issuedAt = Date()
            let action: Action
        }
        let blob = try RelayCipher(key: key).seal(Forged(action: .init(kind: kind, value: 1)), as: .command)
        try await rig.relay.postCommand(blob)

        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.store.status?.isOn == false)
        #expect(!rig.transport.sentFrames.contains(powerOn))
    }

    @Test func commandSealedWithAnotherKeyIsIgnored() async throws {
        let rig = await Rig()
        defer { rig.shutDown() }
        try await rig.store.setPower(true)

        let stranger = RelayCipher(key: Data(repeating: 9, count: 32))
        try await rig.relay.postCommand(try stranger.seal(RemoteCommand(issuedAt: Date(), action: .stop), as: .command))
        try await rig.relay.postCommand("not even base64 !!")

        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.store.status?.isOn == true)
    }

    @Test func staleCommandIsRefused() async throws {
        let rig = await Rig()
        defer { rig.shutDown() }
        try await rig.store.setPower(true)

        let old = RemoteCommand(issuedAt: Date().addingTimeInterval(-600), action: .stop)
        try await rig.relay.postCommand(try RelayCipher(key: key).seal(old, as: .command))

        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.store.status?.isOn == true)
    }

    @Test func replayedCommandActsOnlyOnce() async throws {
        let rig = await Rig()
        defer { rig.shutDown() }
        let blob = try RelayCipher(key: key).seal(RemoteCommand(issuedAt: Date(), action: .setTarget(6)), as: .command)

        try await rig.relay.postCommand(blob)
        #expect(await waitUntil { rig.store.status?.level == 6 })

        try await rig.store.setTarget(2)
        try await rig.relay.postCommand(blob)
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.store.status?.level == 2)
    }

    @Test func statusStopsBeingLiveWhenReportsStop() async {
        let rig = await Rig(liveWindow: 0.15)
        defer { rig.shutDown() }
        rig.bridge.stop()
        #expect(await waitUntil { !rig.remote.isLive })
        #expect(rig.remote.liveStatus == nil)
        #expect(rig.remote.report != nil)

        let before = await rig.relay.postedCommandCount
        await rig.remote.stopHeater()
        #expect(rig.remote.lastFailure?.hasPrefix("Not sent") == true)
        #expect(await rig.relay.postedCommandCount == before)
    }

    @Test func unansweredCommandIsReportedAsUnconfirmed() async throws {
        let rig = await Rig()
        defer { rig.shutDown() }
        try await rig.store.setPower(true)
        #expect(await waitUntil { rig.remote.liveStatus?.isOn == true })

        // The heater goes silent: the bridge keeps publishing, the stop fails.
        rig.transport.repliesToDrop = 1000
        await rig.remote.stopHeater()
        #expect(await waitUntil { rig.remote.lastFailure != nil })
        #expect(rig.remote.pending == nil)
    }

    @Test func silentHeaterRaisesWarningOnRemotePhoneAndClearsWhenItAnswers() async {
        let rig = await Rig(silenceThreshold: 0.2)
        defer { rig.shutDown() }
        var announced: [RemoteWarning] = []
        rig.remote.onWarning = { announced.append($0) }
        #expect(rig.remote.warning == nil)

        // The heater stops answering. The phone beside it stays in contact
        // with the relay, so the warning can get through.
        rig.transport.repliesToDrop = .max
        #expect(await waitUntil { rig.remote.warning != nil })
        #expect(rig.remote.warning?.kind == .heaterNotResponding)
        #expect(rig.remote.warning?.threshold == 0.2)
        #expect(rig.bridge.activeWarning == rig.remote.warning)
        // Contact with the far phone is fine; it is the heater that is silent.
        // Its last report is still passed on, marked as not current.
        #expect(rig.remote.isLive)
        #expect(await waitUntil { rig.remote.report?.heaterConnected == false })
        #expect(rig.remote.liveStatus == nil)
        #expect(rig.remote.report?.status != nil)

        // Several more reports repeat the warning; it is announced only once.
        try? await Task.sleep(for: .milliseconds(120))
        #expect(announced.count == 1)

        rig.transport.repliesToDrop = 0
        #expect(await waitUntil { rig.remote.warning == nil })
        #expect(rig.bridge.activeWarning == nil)
    }

    @Test func noWarningWhenTurnedOff() async throws {
        let rig = await Rig(silenceThreshold: nil)
        defer { rig.shutDown() }
        rig.transport.repliesToDrop = .max
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.remote.warning == nil)
    }

    @Test func thresholdCanBeChangedWhileSharing() async {
        let rig = await Rig(silenceThreshold: 3600)
        defer { rig.shutDown() }
        rig.transport.repliesToDrop = .max
        try? await Task.sleep(for: .milliseconds(150))
        #expect(rig.remote.warning == nil)
        rig.bridge.silenceThreshold = 0.1
        #expect(await waitUntil { rig.remote.warning != nil })
    }

    @Test func oldReportWaitingInRelayIsNotShownAsLive() async throws {
        let relay = InMemoryRelay()
        let old = RemoteReport(sentAt: Date().addingTimeInterval(-300), heaterConnected: true,
                               status: StatusPayload(HeaterStatus(isOn: true, step: .running)))
        try await relay.putStatus(try RelayCipher(key: key).seal(old, as: .status))

        let remote = RemoteHeater(api: relay, key: key)
        remote.start()
        defer { remote.stop() }
        #expect(await waitUntil { remote.report != nil })
        #expect(!remote.isLive)
        #expect(remote.liveStatus == nil)
    }

    @Test func relayOutageIsShownAndRecoveredFrom() async {
        let rig = await Rig()
        defer { rig.shutDown() }
        await rig.relay.setFailure(.badToken)
        #expect(await waitUntil { rig.remote.link == .failing(RelayError.badToken.message) })
        #expect(await waitUntil { rig.bridge.state == .failing(RelayError.badToken.message) })

        await rig.relay.setFailure(nil)
        #expect(await waitUntil { rig.remote.link == .ok && rig.bridge.state == .running })
    }
}

@Suite struct RelayPairingTests {
    @Test func linkRoundTrips() throws {
        let pairing = try RelayPairing.generate(server: "https://relay.example.org/ ", token: " tok ")
        #expect(pairing.server.absoluteString == "https://relay.example.org")
        #expect(pairing.token == "tok")
        #expect(pairing.key.count == 32)
        #expect(pairing.channel.count == 32)
        #expect(try RelayPairing(link: pairing.link + "\n") == pairing)
    }

    @Test func eachPairingGetsItsOwnChannelAndKey() throws {
        let a = try RelayPairing.generate(server: "https://relay.example.org", token: "t")
        let b = try RelayPairing.generate(server: "https://relay.example.org", token: "t")
        #expect(a.channel != b.channel)
        #expect(a.key != b.key)
    }

    @Test(arguments: ["http://localhost:8787", "http://192.168.1.20:8787", "http://vanpi.local:8787", "http://vanpi:8787"])
    func plainHTTPIsAllowedForLocalAddresses(server: String) throws {
        _ = try RelayPairing.generate(server: server, token: "t")
    }

    @Test func plainHTTPIsRefusedForInternetHosts() {
        #expect(throws: RelayPairing.InputError.needsHTTPS) {
            try RelayPairing.generate(server: "http://relay.example.org", token: "t")
        }
    }

    @Test(arguments: ["", "relay.example.org", "ftp://relay.example.org", "https://"])
    func badServerAddressesAreRefused(server: String) {
        #expect(throws: RelayPairing.InputError.badServerAddress) {
            try RelayPairing.generate(server: server, token: "t")
        }
    }

    @Test func emptyTokenIsRefused() {
        #expect(throws: RelayPairing.InputError.missingToken) {
            try RelayPairing.generate(server: "https://relay.example.org", token: "  ")
        }
    }

    @Test(arguments: ["", "hello", "heater-relay:v1:", "heater-relay:v1:AAAA", "heater-relay:v2:e30"])
    func badLinksAreRefused(link: String) {
        #expect(throws: RelayPairing.InputError.badLink) {
            try RelayPairing(link: link)
        }
    }
}

@Suite struct RelayCipherTests {
    private let cipher = RelayCipher(key: key)
    private let command = RemoteCommand(issuedAt: Date(timeIntervalSince1970: 5), action: .setTarget(20))

    @Test func sealThenOpenRoundTrips() throws {
        let blob = try cipher.seal(command, as: .command)
        #expect(try cipher.open(RemoteCommand.self, from: blob, as: .command) == command)
    }

    @Test func sameMessageSealsDifferentlyEachTime() throws {
        #expect(try cipher.seal(command, as: .command) != cipher.seal(command, as: .command))
    }

    @Test func wrongKeyCannotOpen() throws {
        let blob = try cipher.seal(command, as: .command)
        let other = RelayCipher(key: Data(repeating: 1, count: 32))
        #expect(throws: (any Error).self) {
            try other.open(RemoteCommand.self, from: blob, as: .command)
        }
    }

    @Test func blobCannotBeUsedAsTheOtherKind() throws {
        let blob = try cipher.seal(command, as: .status)
        #expect(throws: (any Error).self) {
            try cipher.open(RemoteCommand.self, from: blob, as: .command)
        }
    }

    @Test func tamperedBlobCannotOpen() throws {
        var bytes = [UInt8](Data(base64Encoded: try cipher.seal(command, as: .command))!)
        bytes[bytes.count / 2] ^= 0x01
        #expect(throws: (any Error).self) {
            try cipher.open(RemoteCommand.self, from: Data(bytes).base64EncodedString(), as: .command)
        }
    }
}
