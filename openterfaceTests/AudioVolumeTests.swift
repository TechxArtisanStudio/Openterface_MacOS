import XCTest
@testable import openterface

final class AudioVolumeTests: XCTestCase {

    // MARK: - Clamping

    func testClampPercentKeepsInRangeValues() {
        XCTAssertEqual(AudioVolumeControl.clampPercent(0), 0)
        XCTAssertEqual(AudioVolumeControl.clampPercent(42), 42)
        XCTAssertEqual(AudioVolumeControl.clampPercent(100), 100)
    }

    func testClampPercentLimitsOutOfRangeValues() {
        XCTAssertEqual(AudioVolumeControl.clampPercent(-10), 0)
        XCTAssertEqual(AudioVolumeControl.clampPercent(150), 100)
    }

    func testClampPercentFallsBackForNonFiniteValues() {
        XCTAssertEqual(AudioVolumeControl.clampPercent(.nan), AudioVolumeControl.defaultPercent)
        XCTAssertEqual(AudioVolumeControl.clampPercent(.infinity), AudioVolumeControl.defaultPercent)
        XCTAssertEqual(AudioVolumeControl.clampPercent(-.infinity), AudioVolumeControl.defaultPercent)
    }

    // MARK: - Gain

    func testGainIsLinearPercentage() {
        XCTAssertEqual(AudioVolumeControl.gain(volumePercent: 0, isMuted: false), 0.0)
        XCTAssertEqual(AudioVolumeControl.gain(volumePercent: 50, isMuted: false), 0.5)
        XCTAssertEqual(AudioVolumeControl.gain(volumePercent: 80, isMuted: false), 0.8, accuracy: 0.0001)
        XCTAssertEqual(AudioVolumeControl.gain(volumePercent: 100, isMuted: false), 1.0)
    }

    func testGainClampsOutOfRangeVolume() {
        XCTAssertEqual(AudioVolumeControl.gain(volumePercent: -20, isMuted: false), 0.0)
        XCTAssertEqual(AudioVolumeControl.gain(volumePercent: 300, isMuted: false), 1.0)
    }

    func testMuteOverridesStoredVolume() {
        XCTAssertEqual(AudioVolumeControl.gain(volumePercent: 100, isMuted: true), 0.0)
        XCTAssertEqual(AudioVolumeControl.gain(volumePercent: 80, isMuted: true), 0.0)
        XCTAssertTrue(AudioVolumeControl.isSilent(volumePercent: 80, isMuted: true))
        XCTAssertFalse(AudioVolumeControl.isSilent(volumePercent: 80, isMuted: false))
        XCTAssertTrue(AudioVolumeControl.isSilent(volumePercent: 0, isMuted: false))
    }

    // MARK: - Display

    func testDisplayPercentRoundsAndClamps() {
        XCTAssertEqual(AudioVolumeControl.displayPercent(79.4), 79)
        XCTAssertEqual(AudioVolumeControl.displayPercent(79.6), 80)
        XCTAssertEqual(AudioVolumeControl.displayPercent(140), 100)
        XCTAssertEqual(AudioVolumeControl.displayPercent(-5), 0)
    }

    func testSpeakerSymbolReflectsVolumeAndMute() {
        XCTAssertEqual(AudioVolumeControl.speakerSymbolName(volumePercent: 80, isMuted: true), "speaker.slash.fill")
        XCTAssertEqual(AudioVolumeControl.speakerSymbolName(volumePercent: 0, isMuted: false), "speaker.slash.fill")
        XCTAssertEqual(AudioVolumeControl.speakerSymbolName(volumePercent: 10, isMuted: false), "speaker.wave.1.fill")
        XCTAssertEqual(AudioVolumeControl.speakerSymbolName(volumePercent: 50, isMuted: false), "speaker.wave.2.fill")
        XCTAssertEqual(AudioVolumeControl.speakerSymbolName(volumePercent: 80, isMuted: false), "speaker.wave.3.fill")
    }
}

final class AudioDeviceMatcherTests: XCTestCase {

    func testMatchesCaseAndWhitespaceVariants() {
        XCTAssertTrue(AudioDeviceMatcher.name("openterfaceA", matchesAnyOf: ["OpenterfaceA", "USB2 Digital Audio"]))
        XCTAssertTrue(AudioDeviceMatcher.name(" OpenterfaceA ", matchesAnyOf: ["OpenterfaceA"]))
        XCTAssertTrue(AudioDeviceMatcher.name("usb2 digital audio", matchesAnyOf: ["USB2 Digital Audio"]))
    }

    func testRecognizesOpenterfaceInputFamily() {
        XCTAssertTrue(AudioDeviceMatcher.isOpenterfaceInput("openterfaceA"))
        XCTAssertTrue(AudioDeviceMatcher.isOpenterfaceInput("OpenterfaceA"))
        XCTAssertTrue(AudioDeviceMatcher.isOpenterfaceInput("USB2 Digital Audio"))
        XCTAssertTrue(AudioDeviceMatcher.isOpenterfaceInput("USB Digital Audio"))
    }

    func testRejectsUnrelatedDevices() {
        XCTAssertFalse(AudioDeviceMatcher.isOpenterfaceInput("Background Music"))
        XCTAssertFalse(AudioDeviceMatcher.isOpenterfaceInput("Mac mini Speakers"))
        XCTAssertFalse(AudioDeviceMatcher.isOpenterfaceInput("EarPods Microphone"))
        XCTAssertFalse(AudioDeviceMatcher.isOpenterfaceInput(""))
        XCTAssertFalse(AudioDeviceMatcher.name("EarPods Microphone", matchesAnyOf: ["OpenterfaceA", "USB2 Digital Audio"]))
    }

    func testOpenterfaceFamilyNamesAreInterchangeable() {
        XCTAssertTrue(AudioDeviceMatcher.name("openterfaceA", matchesAnyOf: ["USB2 Digital Audio"]))
        XCTAssertTrue(AudioDeviceMatcher.name("USB2 Digital Audio", matchesAnyOf: ["OpenterfaceA"]))
    }
}
