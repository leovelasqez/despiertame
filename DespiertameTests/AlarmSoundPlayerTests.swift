import XCTest
@testable import Despiertame

@MainActor
final class AlarmSoundPlayerTests: XCTestCase {
    private let audio = FakeAudio()

    /// La alarma salta durante una llamada y empieza a sonar en cuanto se puede.
    func testAlarmIsRetriedUntilItSounds() async throws {
        let player = AlarmSoundPlayer(output: audio.output)
        defer { player.stopAll() }
        audio.isBusy = true
        player.startAlarm()
        XCTAssertEqual(player.mode, .alarm)
        XCTAssertFalse(audio.alarmIsPlaying)
        XCTAssertNotNil(player.lastErrorMessage)

        audio.isBusy = false
        try await Task.sleep(for: .seconds(AlarmSoundPlayer.retryInterval + 0.5))
        XCTAssertTrue(audio.alarmIsPlaying)
        XCTAssertNil(player.lastErrorMessage)
    }

    /// Una llamada corta el tono sin que iOS avise de que ha terminado.
    func testAlarmResumesAfterBeingCutOff() {
        let player = AlarmSoundPlayer(output: audio.output)
        defer { player.stopAll() }
        player.startAlarm()
        audio.players["alarm"]?.stop()
        player.ensurePlaying()
        XCTAssertTrue(audio.alarmIsPlaying)
    }

    func testStoppedAlarmIsNotRetried() {
        let player = AlarmSoundPlayer(output: audio.output)
        audio.isBusy = true
        player.startAlarm()
        player.stopAlarm(resumeKeepAlive: false)
        audio.isBusy = false
        player.ensurePlaying()
        XCTAssertFalse(audio.alarmIsPlaying)
        XCTAssertEqual(player.mode, .idle)
        XCTAssertNil(player.lastErrorMessage)
    }

    func testKeepAliveRestartsAfterBeingCutOff() {
        let player = AlarmSoundPlayer(output: audio.output)
        defer { player.stopAll() }
        player.startKeepAlive()
        audio.players["silence"]?.stop()
        player.ensurePlaying()
        XCTAssertEqual(player.mode, .keepAlive)
        XCTAssertTrue(audio.silenceIsPlaying)
    }

    func testEndingTestLeavesRealAlarmAlone() {
        let player = AlarmSoundPlayer(output: audio.output)
        defer { player.stopAll() }
        player.startTest()
        player.startAlarm()
        player.stopTest(resumeKeepAlive: true)
        XCTAssertEqual(player.mode, .alarm)
        XCTAssertTrue(audio.alarmIsPlaying)
    }

    func testTestDoesNotStartOverRealAlarm() {
        let player = AlarmSoundPlayer(output: audio.output)
        defer { player.stopAll() }
        player.startAlarm()
        player.startTest()
        XCTAssertEqual(player.mode, .alarm)
    }
}
