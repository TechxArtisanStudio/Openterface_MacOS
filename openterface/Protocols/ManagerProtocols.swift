/*
* ========================================================================== *
*                                                                            *
*    This file is part of the Openterface Mini KVM                           *
*                                                                            *
*    Copyright (C) 2024   <info@openterface.com>                             *
*                                                                            *
*    This program is free software: you can redistribute it and/or modify    *
*    it under the terms of the GNU General Public License as published by    *
*    the Free Software Foundation version 3.                                 *
*                                                                            *
*    This program is distributed in the hope that it will be useful, but     *
*    WITHOUT ANY WARRANTY; without even the implied warranty of              *
*    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU        *
*    General Public License for more details.                                *
*                                                                            *
*    You should have received a copy of the GNU General Public License       *
*    along with this program. If not, see <http://www.gnu.org/licenses/>.    *
*                                                                            *
* ========================================================================== *
*/

import Foundation
import AVFoundation
import CoreGraphics
import SwiftUI
import ORSSerial

// MARK: - Audio Device Structure

/// Audio device structure for dropdown selection
struct AudioDevice: Identifiable, Equatable {
    var id: AudioDeviceID { deviceID } // Use deviceID as the id for consistency
    let deviceID: AudioDeviceID
    let name: String
    let isInput: Bool
    
    static func == (lhs: AudioDevice, rhs: AudioDevice) -> Bool {
        return lhs.deviceID == rhs.deviceID
    }
}

// MARK: - Core Manager Protocols

/// Protocol for video capture and management functionality
protocol VideoManagerProtocol: AnyObject {
    var isVideoGranted: Bool { get }
    var captureSession: AVCaptureSession! { get }
    var dimensions: CMVideoDimensions { get }
    var isVideoConnected: Bool { get }
    var outputDelegate: VideoOutputDelegate? { get }
    
    func checkAuthorization()
    func prepareVideo()
    func startVideoSession()
    func stopVideoSession()
    func restartVideoSession()
    func tearDownSessionForFirmware()
    func setupSession()
    func addInput(_ input: AVCaptureInput)
    func matchesLocalID(_ uniqueID: String, _ locationID: String) -> Bool
}

/// Protocol for HID device communication and hardware control
protocol HIDManagerProtocol: AnyObject {
    var device: IOHIDDevice? { get }
    var isOpen: Bool { get }
    
    func startHID()
    func closeHID()
    func startCommunication()
    func stopAllHIDOperations()
    func restartHIDOperations()
    
    func getResolution() -> (width: Int, height: Int)?
    func getFps() -> Float?
    func getSwitchStatus() -> Bool
    func getHDMIStatus() -> Bool
    func getSoftwareSwitchDirection() -> SDCardDirection
    func getVersion() -> String?
    
    func setUSBtoHost()
    func setUSBtoTarget()
    
    func writeEeprom(address: UInt16, data: Data) -> Bool
    func writeEeprom(address: UInt16, data: Data, progressCallback: ((Double) -> Void)?) -> Bool
    func readEeprom(address: UInt16, length: UInt8) -> Data?
    func readVideoNameFromEeprom() -> String?
    
    // Timing information methods
    func getInputHTotal() -> Int?
    func getInputVTotal() -> Int?
    func getInputHst() -> Int?
    func getInputVst() -> Int?
    func getInputHsyncWidth() -> Int?
    func getInputVsyncWidth() -> Int?
    func getPixelClock() -> UInt32?
    
    // MARK: - HAL Integration Methods (Optional - with default implementations)
    func getHALVideoSignalStatus() -> VideoSignalStatus?
    func getHALVideoTimingInfo() -> VideoTimingInfo?
    func halSupportsHIDFeature(_ feature: String) -> Bool
    func getHALHIDCapabilities() -> [String]
    func initializeHALAwareHID() -> Bool
    func getHALSystemInfo() -> String
}

/// Protocol for serial port communication
protocol SerialPortManagerProtocol: AnyObject {
    var isDeviceReady: Bool { get set }
    var baudrate: Int { get }
    var serialPort: ORSSerialPort? { get }
    var lastSerialDate: Date? { get }
    
    func tryOpenSerialPort(priorityBaudrate: Int?)
    func tryOpenSerialPortForCH32V208()
    func tryOpenSerialPortForCH32V208Sync(timeout: TimeInterval) -> Bool
    func closeSerialPort()
    func openSerialPort( baudrate: Int)
    func pauseConnectionAttempts()
    func resumeConnectionAttempts()
    func sendAsyncCommand(command: [UInt8], force: Bool)
    
    func getChipParameterCfg()
    func resetHidChip()
    func resetHidChipToFactory(completion: @escaping (Bool) -> Void)
    func getHidInfo()
    
    // CH32V208 SD card switching helpers (Async)
    func setSdToHost(force: Bool, completion: @escaping (Bool) -> Void)
    func setSdToTarget(force: Bool, completion: @escaping (Bool) -> Void)
    func querySdDirection(force: Bool, completion: @escaping (SDCardDirection?) -> Void)
    func querySdDirectionSync(timeout: TimeInterval, force: Bool) -> SDCardDirection?
    
    // CH9329 DTR/RTS control methods
    func setDTR(_ enabled: Bool)
    func lowerDTR()
    func raiseDTR()
    func setRTS(_ enabled: Bool) -> Bool
    func lowerRTS() -> Bool
    func raiseRTS() -> Bool
}

/// Protocol for audio streaming and management
protocol AudioManagerProtocol: AnyObject {
    var isAudioDeviceConnected: Bool { get }
    var isAudioPlaying: Bool { get }
    var statusMessage: String { get }
    var microphonePermissionGranted: Bool { get }
    var showingPermissionAlert: Bool { get }
    
    // Separate input and output device management
    var availableInputDevices: [AudioDevice] { get }
    var availableOutputDevices: [AudioDevice] { get }
    var selectedInputDevice: AudioDevice? { get }
    var selectedOutputDevice: AudioDevice? { get }
    var isAudioEnabled: Bool { get }
    var volumePercent: Double { get }
    var isMuted: Bool { get }
    
    
    func initializeAudio()
    func checkMicrophonePermission()
    func prepareAudio()
    func startAudioSession()
    func stopAudioSession()
    func setAudioEnabled(_ enabled: Bool)
    func setVolumePercent(_ percent: Double)
    func setMuted(_ muted: Bool)
    func openSystemPreferences()
    func updateAvailableAudioDevices()
    
    // New device selection methods
    func selectInputDevice(_ device: AudioDevice)
    func selectOutputDevice(_ device: AudioDevice)
    
    // Audio device utilities
    func getAudioDeviceByNames(names: [String]) -> AudioDeviceID?
}

/// Protocol for USB device enumeration and management
protocol USBDevicesManagerProtocol: AnyObject {
    func update()
    func isOpenterfaceConnected() -> Bool
    func isCH9329Connected() -> Bool
    func isCH32V208Connected() -> Bool
    func getExpectedSerialDevicePath() -> String?
    func getDeviceGroupsInfo() -> [String]
}

/// Protocol for firmware update operations
protocol FirmwareManagerProtocol: AnyObject {
    var isUpdating: Bool { get }
    var updateProgress: Double { get }
    var statusMessage: String { get }
    
    func updateFirmware(from url: URL) async throws
    func validateFirmware(_ data: Data) throws -> Bool
    func writeFirmwareToDevice(_ data: Data) async throws -> Bool
    func flashExternalFirmware(_ data: Data) async throws -> Bool
    func backupExternalFirmware(to url: URL, withTotalSize size: Int) async throws -> Bool
    func restoreExternalFirmware(from url: URL) async throws -> Bool
    func stopAllOperations()
    func restartOperations()
}

/// Protocol for status bar integration
protocol StatusBarManagerProtocol: AnyObject {
    func setupStatusBar()
    func updateStatusBar()
    func removeStatusBar()
}

/// Protocol for logging functionality
protocol LoggerProtocol: AnyObject {
    var SerialDataPrint: Bool { get set }
    var MouseEventPrint: Bool { get set }
    var KeyboardEventPrint: Bool { get set }
    var HalPrint: Bool {get set}
    var logToFile: Bool { get set }
    
    func log(content: String)
    func setLogLevel(_ level: LogLevel)
    func clearLogs()
    
    // File logging methods
    func writeLogFile(string: String)
    func closeLogFile()
    func openLogFile()
    func checkLogFileExist() -> Bool
    func createLogFile()
}

/// Protocol for keyboard management
protocol KeyboardManagerProtocol: AnyObject {
    func sendKeyboardInput(_ input: KeyboardInput)
    func sendSpecialKey(_ key: SpecialKey)
    func executeKeyboardMacro(_ macro: KeyboardMacro)
    func sendTextToKeyboard(text: String)
    func cancelPaste()
    func resetPasteResult()
    func releaseAllModifierKeysForPaste()
}

/// Protocol for mouse management
protocol MouseManagerProtocol: AnyObject {
    func sendMouseInput(_ input: MouseInput)
    func setMouseMode(_ mode: MouseMode)
    func forceStopAllMouseLoops()
    func testMouseMonitor()
    func getMouseLoopRunning() -> Bool
    func stopMouseLoop()
    func runMouseLoop()
    
    // HID-specific mouse control methods
    func enableHIDMouseMode()
    func disableHIDMouseMode()
    func isHIDMouseModeActive() -> Bool
}

/// Protocol for host system integration
protocol HostManagerProtocol: AnyObject {
    func setupHostIntegration()
    func handleHostEvents()
    func cleanupHostIntegration()
    func handleKeyboardEvent(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags, isKeyDown: Bool)
    func handleRelativeMouseAction(dx: Int, dy: Int, mouseEvent: UInt8, wheelMovement: Int, dragged: Bool)
    func handleAbsoluteMouseAction(x: Int, y: Int, mouseEvent: UInt8, wheelMovement: Int)
    func moveToAppCenter()
}

/// Protocol for tip layer management and on-screen notifications
protocol TipLayerManagerProtocol: AnyObject {
    func showTip(text: String, yOffset: CGFloat, window: NSWindow?)
    func showTip(text: String, yOffset: CGFloat, fontSize: CGFloat?, window: NSWindow?)
}

/// Protocol for floating keyboard window management
protocol FloatingKeyboardManagerProtocol: AnyObject {
    func showFloatingKeysWindow()
    func closeFloatingKeysWindow()
    func setFloatingKeyboardHeight(_ height: CGFloat)
}

/// Protocol for OCR (Optical Character Recognition) functionality
protocol OCRManagerProtocol: AnyObject {
    func performOCR(on image: CGImage, completion: @escaping (OCRResult) -> Void)
    func performOCR(on rect: NSRect?, completion: @escaping (OCRResult) -> Void)
    func captureScreenArea(_ rect: NSRect?) -> NSImage?
    func performOCROnSelectedArea(completion: @escaping (OCRResult) -> Void)
    func handleAreaSelectionComplete()
    func startAreaSelection()
    func cancelAreaSelection()
    var isAreaSelectionActive: Bool { get }
}

/// Protocol for clipboard content management and history tracking
protocol ClipboardManagerProtocol: AnyObject {
    var currentClipboardContent: String? { get }
    var clipboardHistory: [ClipboardItem] { get }
    
    func startMonitoring()
    func stopMonitoring()
    func addToHistory(_ content: String)
    func clearHistory()
    func copyToClipboard(_ content: String)
    func handlePasteRequest()
    func handlePasteRequest(with content: String)
}

/// Protocol for camera and video recording functionality
protocol CameraManagerProtocol: AnyObject {
    var isRecording: Bool { get }
    var canTakePicture: Bool { get }
    var statusMessage: String { get }
    
    func takePicture()
    func startVideoRecording()
    func stopVideoRecording()
    func getRecordingDuration() -> TimeInterval
    func getSavedFilesDirectory() -> URL?
    func updateStatus()
}

/// Protocol for permission management
protocol PermissionManagerProtocol: AnyObject {
    func isAccessibilityPermissionGranted() -> Bool
    func requestAccessibilityPermission()
    func showPermissionStatus()
}

protocol SwitchableUSBManagerProtocol: AnyObject {
    func toggleUSB(toTarget: Bool)
}

/// Protocol for protocol-mode orchestration (KVM vs VNC)
protocol ConnectionProtocolManagerProtocol: AnyObject {
    var currentMode: ConnectionProtocolMode { get }
    func applyConnectionMode(_ mode: ConnectionProtocolMode, reason: String)
}

/// Protocol for VNC client lifecycle and I/O hooks
protocol VNCClientManagerProtocol: AnyObject {
    var isConnected: Bool { get }
    var host: String { get }
    var port: Int { get }
    var currentFrame: CGImage? { get }

    func connect(host: String, port: Int, password: String?)
    func disconnect()
    func sendPointerEvent(x: Int, y: Int, buttonMask: UInt8)
    func sendKeyEvent(keySym: UInt32, isDown: Bool)
    func sendClipboardText(_ text: String)
}

/// Protocol for RDP client lifecycle and I/O hooks
protocol RDPClientManagerProtocol: AnyObject {
    var isConnected: Bool { get }
    var host: String { get }
    var port: Int { get }
    var currentFrame: CGImage? { get }
    var framebufferSize: CGSize { get }

    func connect(host: String, port: Int, username: String, password: String, domain: String)
    func disconnect()
    func sendPointerEvent(x: Int, y: Int, flags: UInt16)
    func sendKeyEvent(scanCode: UInt16, flags: UInt16)
    func sendClipboardText(_ text: String)
    func handleKeyEvent(_ event: NSEvent, isDown: Bool)
    func handleFlagsChanged(_ event: NSEvent)
}

// MARK: - Supporting Types

enum LogLevel {
    case debug, info, warning, error
}

enum MouseMode {
    case absolute, relative
}

struct KeyboardInput {
    let keyCode: UInt16
    let modifiers: NSEvent.ModifierFlags
}

struct MouseInput {
    let x: CGFloat
    let y: CGFloat
    let buttons: MouseButtons
}

struct MouseButtons {
    let left: Bool
    let right: Bool
    let middle: Bool
}

struct SpecialKey {
    let keyCode: UInt16
    let name: String
}

struct KeyboardMacro {
    let name: String
    let sequence: [KeyboardInput]
}

// MARK: - OCR Supporting Types

enum OCRResult {
    case success(String)
    case noTextFound
    case failed(Error)
}

// MARK: - Parallel Manager Protocol

/// Protocol for parallel mode management functionality
protocol ParallelManagerProtocol: AnyObject {
    var isParallelModeEnabled: Bool { get }
    var isMouseInTarget: Bool { get }
    
    func enterParallelMode()
    func exitParallelMode()
    func toggleParallelMode()
    func shouldPreventTermination() -> Bool
}

// MARK: - Chat Manager Protocols

enum ChatRole: String, Codable {
    case system
    case user
    case assistant
}

/// A tappable suggestion shown beneath an assistant bubble.
/// The user taps one to send `sendText` as if they had typed it.
struct ChatQuickReply: Identifiable, Codable, Equatable {
    let id: UUID
    let label: String      // button text shown in the UI
    let sendText: String   // text submitted when the button is tapped

    init(id: UUID = UUID(), label: String, sendText: String) {
        self.id = id
        self.label = label
        self.sendText = sendText
    }
}

struct ChatMessage: Identifiable, Codable, Equatable {
    let id: UUID
    let role: ChatRole
    let content: String
    let createdAt: Date
    let attachmentFilePath: String?
    let guideActionRect: CGRect?
    let guideShortcut: String?
    let guideTool: String?
    /// Optional one-tap reply chips rendered beneath this bubble.
    let quickReplies: [ChatQuickReply]

    init(id: UUID = UUID(), role: ChatRole, content: String, createdAt: Date = Date(), attachmentFilePath: String? = nil, guideActionRect: CGRect? = nil, guideShortcut: String? = nil, guideTool: String? = nil, quickReplies: [ChatQuickReply] = []) {
        self.id = id
        self.role = role
        self.content = content
        self.createdAt = createdAt
        self.attachmentFilePath = attachmentFilePath
        self.guideActionRect = guideActionRect
        self.guideShortcut = guideShortcut
        self.guideTool = guideTool
        self.quickReplies = quickReplies
    }
}

enum ChatTaskStatus: String, Codable {
    case pending
    case approved
    case running
    case completed
    case failed
    case skipped
}

enum ChatPlanStatus: String, Codable {
    case draft
    case awaitingApproval
    /// Plan has been approved; the agent is currently verifying the target OS before execution begins.
    case awaitingOSConfirmation
    case approved
    case running
    case completed
    case failed
    case cancelled
}

struct ChatTask: Identifiable, Codable, Equatable {
    let id: UUID
    let title: String
    let detail: String
    let agentName: String
    let toolName: String
    var status: ChatTaskStatus
    var resultSummary: String?
    var inputTokenCount: Int?
    var outputTokenCount: Int?

    init(
        id: UUID = UUID(),
        title: String,
        detail: String,
        agentName: String,
        toolName: String,
        status: ChatTaskStatus = .pending,
        resultSummary: String? = nil,
        inputTokenCount: Int? = nil,
        outputTokenCount: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.agentName = agentName
        self.toolName = toolName
        self.status = status
        self.resultSummary = resultSummary
        self.inputTokenCount = inputTokenCount
        self.outputTokenCount = outputTokenCount
    }
}

struct ChatExecutionPlan: Identifiable, Codable, Equatable {
    let id: UUID
    let goal: String
    let summary: String
    var status: ChatPlanStatus
    let createdAt: Date
    var tasks: [ChatTask]

    init(
        id: UUID = UUID(),
        goal: String,
        summary: String,
        status: ChatPlanStatus = .draft,
        createdAt: Date = Date(),
        tasks: [ChatTask]
    ) {
        self.id = id
        self.goal = goal
        self.summary = summary
        self.status = status
        self.createdAt = createdAt
        self.tasks = tasks
    }
}

@MainActor
protocol ChatManagerProtocol: AnyObject {
    var messages: [ChatMessage] { get }
    var isSending: Bool { get }
    var lastError: String? { get }
    var currentPlan: ChatExecutionPlan? { get }

    func sendMessage(_ text: String, attachmentFileURL: URL?)
    func cancelSending()
    func clearHistory()
    func approveCurrentPlan()
    func clearCurrentPlan()
}

extension ChatManagerProtocol {
    func sendMessage(_ text: String) {
        sendMessage(text, attachmentFileURL: nil)
    }
}

@MainActor
protocol ChatWindowManagerProtocol: AnyObject {
    func showChatWindow()
    func hideChatWindow()
    func toggleChatWindow()
    func updateDockPosition(animated: Bool)
    func closeChatWindow()
}
