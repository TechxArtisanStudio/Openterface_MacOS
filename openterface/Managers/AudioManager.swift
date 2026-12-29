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



import SwiftUI
import AVFoundation
import CoreAudio
import Combine

// Audio management class
class AudioManager: ObservableObject, AudioManagerProtocol {
    private lazy var logger: LoggerProtocol = DependencyContainer.shared.resolve(LoggerProtocol.self)
    
    // Published properties for UI status display
    @Published var isAudioDeviceConnected: Bool = false
    @Published var isAudioPlaying: Bool = false
    @Published var statusMessage: String = "Checking audio devices..."
    @Published var microphonePermissionGranted: Bool = false
    @Published var showingPermissionAlert: Bool = false

    // Output volume / mute (mirrors the Essential audio popover: 0...100%)
    @Published private(set) var volumePercent: Double
    @Published private(set) var isMuted: Bool = false
    
    // Separate input and output device management
    @Published var availableInputDevices: [AudioDevice] = []
    @Published var availableOutputDevices: [AudioDevice] = []
    @Published var selectedInputDevice: AudioDevice?
    @Published var selectedOutputDevice: AudioDevice?
    
    
    // Singleton instance
    static let shared = AudioManager()
    
    // Audio engine
    private var engine: AVAudioEngine!
    // Audio device ID
    private var audioDeviceId: AudioDeviceID? = nil
    // Cancellable storage
    private var cancellables = Set<AnyCancellable>()
    // Audio property listener ID
    private var audioPropertyListenerID: AudioObjectPropertyListenerBlock?
    // Flag to control auto-start behavior
    private var autoStartEnabled: Bool = false
    // Debounce timer for device change listener to prevent rapid re-triggers
    private var deviceChangeDebounceTimer: Timer?
    // Flag to track if listener has been set up to prevent duplicate registrations
    private var isAudioListenerSetup: Bool = false
    // Flag to track if audio has been initialized to prevent duplicate initialization
    private var isAudioInitialized: Bool = false
    // Incremented whenever an audio session is started or stopped so that
    // delayed start callbacks from an older session can be discarded.
    private var sessionGeneration: Int = 0
    // True once the current engine has had its input node connected.
    private var hasConnectedAudioNodes: Bool = false
    
    // Computed property to check if audio is currently enabled
    var isAudioEnabled: Bool {
        return autoStartEnabled
    }
    
    init() {
        engine = AVAudioEngine()
        
        // Ensure not to automatically check microphone permission and start audio at initialization, wait for external explicit call
        // Ensure the app appears in the permission list
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
        
        // Load the saved audio enabled state from UserSettings
        self.autoStartEnabled = UserSettings.shared.isAudioEnabled

        // Load the persisted output volume (percentage, default 80% like the Rust app)
        self.volumePercent = AudioVolumeControl.clampPercent(Double(UserSettings.shared.audioVolumePercent))
        
        // Initialize available audio devices and automatically select OpenterfaceA
        updateAvailableAudioDevices()
    }
    
    deinit {
        stopAudioSession()
        deviceChangeDebounceTimer?.invalidate()
        cleanupListeners()
    }
    
    // Explicitly separate initialization and audio check, requiring external call
    func initializeAudio() {
        // Prevent multiple initialization calls
        guard !isAudioInitialized else {
            logger.log(content: "AudioManager: Already initialized, skipping duplicate initialization")
            return
        }
        
        isAudioInitialized = true
        logger.log(content: "AudioManager: Initializing audio system")
        
        // Check microphone permission first. When permission is already granted
        // checkMicrophonePermission() starts the audio session automatically if
        // audio was enabled in the previous session (single start path).
        checkMicrophonePermission()
    }
    
    // Get all available audio input and output devices
    func updateAvailableAudioDevices() {        
        // Test: Try to get default input device first
        var defaultInputDeviceID: AudioDeviceID = 0
        var propertySize = UInt32(MemoryLayout<AudioDeviceID>.size)
        var inputAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        let defaultResult = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &inputAddress,
            0,
            nil,
            &propertySize,
            &defaultInputDeviceID
        )
        
        if defaultResult == noErr && defaultInputDeviceID != kAudioObjectUnknown {
            if let defaultDeviceName = getAudioDeviceName(for: defaultInputDeviceID) {
                logger.log(content: "AudioManager: Default input device: \(defaultDeviceName) (ID: \(defaultInputDeviceID))")
            }
        } else {
            logger.log(content: "AudioManager: No default input device found or error: \(defaultResult)")
        }
        
        var propSize: UInt32 = 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        // Get property data size
        var result = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &propSize
        )
        
        guard result == noErr else {
            logger.log(content: "AudioManager: Failed to get property data size, error: \(result)")
            return
        }

        // Calculate device count and prepare array
        let deviceCount = Int(propSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = Array<AudioDeviceID>(repeating: 0, count: deviceCount)
        logger.log(content: "AudioManager: Found \(deviceCount) total audio devices")

        // Get device IDs
        result = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &propSize,
            &deviceIDs
        )
        
        guard result == noErr else {
            logger.log(content: "AudioManager: Failed to get device IDs, error: \(result)")
            return
        }

        var inputDevices: [AudioDevice] = []
        var outputDevices: [AudioDevice] = []
        var openterfaceDevice: AudioDevice? = nil
        
        // Search for input and output devices
        for deviceID in deviceIDs {
            if let deviceName = getAudioDeviceName(for: deviceID) {
                let isInput = isInputDevice(deviceID: deviceID)
                let isOutput = isOutputDevice(deviceID: deviceID)

                if isInput {
                    let audioDevice = AudioDevice(deviceID: deviceID, name: deviceName, isInput: true)
                    if isAggregateDevice(deviceID: deviceID) {
                        continue
                    }
                    inputDevices.append(audioDevice)
                    logger.log(content: "Found input device: \(deviceName)")
                    
                    // Mark Openterface audio input device for selection (name casing varies by firmware/OS)
                    if AudioDeviceMatcher.isOpenterfaceInput(deviceName) {
                        openterfaceDevice = audioDevice
                        logger.log(content: "AudioManager: Openterface audio input found: \(deviceName)")
                    }
                }
                
                if isOutput {
                    let audioDevice = AudioDevice(deviceID: deviceID, name: deviceName, isInput: false)
                    if isAggregateDevice(deviceID: deviceID) {
                        continue
                    }
                    outputDevices.append(audioDevice)
                    logger.log(content: "Found output device: \(deviceName)")
                }
            }
        }
        
        logger.log(content: "Total input devices found: \(inputDevices.count)")
        logger.log(content: "Total output devices found: \(outputDevices.count)")

        // Update UI on main queue - both devices list and selection together
        DispatchQueue.main.async {
            self.availableInputDevices = inputDevices
            self.availableOutputDevices = outputDevices
            
            self.logger.log(content: "AudioManager: Updated device arrays")
            
            // Only auto-select OpenterfaceA if no input device is currently selected
            if let openterfaceDevice = openterfaceDevice, self.selectedInputDevice == nil {
                self.selectedInputDevice = openterfaceDevice
                self.logger.log(content: "AudioManager: Auto-selected OpenterfaceA as default audio input")
            }
            
            // Auto-select first available output device if none selected
            if self.selectedOutputDevice == nil && !outputDevices.isEmpty {
                self.selectedOutputDevice = outputDevices.first!
                self.logger.log(content: "AudioManager: Auto-selected first output device: \(outputDevices.first!.name)")
            }
        }
    }
    
    // Check if device is an input device
    private func isInputDevice(deviceID: AudioDeviceID) -> Bool {
        numberOfStreams(deviceID: deviceID, scope: kAudioDevicePropertyScopeInput) > 0
    }
    
    // Check if device is an output device
    private func isOutputDevice(deviceID: AudioDeviceID) -> Bool {
        numberOfStreams(deviceID: deviceID, scope: kAudioDevicePropertyScopeOutput) > 0
    }
    
    // Number of audio streams exposed by the device in the given scope.
    //
    // The buffer list returned by CoreAudio is variable-sized (4 bytes + one
    // AudioBuffer per stream). Allocating only `MemoryLayout<AudioBufferList>`
    // (one buffer) overflows the heap for multi-stream devices, which can
    // corrupt memory and crash the app during device enumeration.
    private func numberOfStreams(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var propSize: UInt32 = 0
        let sizeResult = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &propSize)
        guard sizeResult == noErr, propSize > 0 else {
            return 0
        }
        
        let rawPointer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(propSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPointer.deallocate() }
        
        var writableSize = propSize
        let getResult = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &writableSize, rawPointer)
        guard getResult == noErr else {
            return 0
        }
        
        let bufferList = UnsafeMutableAudioBufferListPointer(
            rawPointer.assumingMemoryBound(to: AudioBufferList.self)
        )
        return bufferList.count
    }
    
    // Check if device is an aggregate device
    private func isAggregateDevice(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyClass,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var propSize: UInt32 = 0
        let result = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &propSize)
        guard result == noErr && propSize > 0 else {
            return false
        }

        let count = max(1, Int(propSize) / MemoryLayout<AudioClassID>.size)
        let classIDPtr = UnsafeMutablePointer<AudioClassID>.allocate(capacity: count)
        defer { classIDPtr.deallocate() }

        var writablePropSize = propSize
        let getResult = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &writablePropSize, classIDPtr)
        guard getResult == noErr else { return false }

        return classIDPtr.pointee == kAudioAggregateDeviceClassID
    }
    
    // Select an audio device for input
    func selectInputDevice(_ device: AudioDevice) {
        // Find the device in our available devices list to ensure object identity consistency
        guard let existingDevice = availableInputDevices.first(where: { $0.deviceID == device.deviceID }) else {
            logger.log(content: "Device not found in available devices list: \(device.name)")
            return
        }
        
        DispatchQueue.main.async {
            self.selectedInputDevice = existingDevice
        }
        
        // Stop current session if running
        if engine.isRunning {
            stopAudioSession()
        }
        
        // Update the internal device ID
        self.audioDeviceId = device.deviceID
        
        // Restart session if auto-start is enabled
        if autoStartEnabled {
            // Small delay to ensure proper device switching
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.startAudioSession()
            }
        }
        
        logger.log(content: "Audio device selected: \(device.name)")
    }
    
    // Check microphone permission
    func checkMicrophonePermission() {
        // Create a temporary AVCaptureDevice session to trigger permission request
        // _ = AVCaptureSession()
        
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            // Already have permission, can proceed
            self.microphonePermissionGranted = true
            DispatchQueue.main.async {
                self.statusMessage = "Microphone permission granted"
                // Setup listener after permission is confirmed
                self.setupAudioDeviceChangeListener()
                if self.autoStartEnabled {
                    self.logger.log(content: "Audio was previously enabled, attempting to start automatically")
                    self.prepareAudio()
                }
            }
            
        case .notDetermined:
            // Haven't requested permission yet, need to request
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.microphonePermissionGranted = true
                        self?.statusMessage = "Microphone permission granted"
                        self?.setupAudioDeviceChangeListener()
                        if self?.autoStartEnabled == true {
                            self?.logger.log(content: "Audio was previously enabled, attempting to start automatically")
                            self?.prepareAudio()
                        }
                    } else {
                        self?.microphonePermissionGranted = false
                        self?.statusMessage = "Microphone permission needed to play audio"
                        self?.showingPermissionAlert = true
                    }
                }
            }
            
        case .denied, .restricted:
            // Permission denied or restricted
            self.microphonePermissionGranted = false
            DispatchQueue.main.async {
                self.statusMessage = "Microphone permission needed to play audio"
                self.showingPermissionAlert = true
            }
            
        @unknown default:
            break
        }
    }
    
    // Open system preferences
    func openSystemPreferences() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }
    
    // Prepare audio processing
    func prepareAudio() {
        // Don't proceed without microphone permission
        if !microphonePermissionGranted {
            DispatchQueue.main.async {
                self.statusMessage = "Microphone permission needed to play audio"
                self.showingPermissionAlert = true
            }
            return
        }
        
        DispatchQueue.main.async {
            self.statusMessage = "Searching for audio devices..."
        }
        
        // Update available devices first
        updateAvailableAudioDevices()
        
        if self.audioDeviceId != nil {
            return
        }
        
        // Remember which session we are preparing for so a stale callback
        // (e.g. after the user toggled audio off) does not start the engine.
        let generation = sessionGeneration
        
        // Search for audio devices with a slight delay to ensure device initialization
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self else { return }
            guard self.sessionGeneration == generation else { return }
            
            // Use selected device if available, otherwise try to find OpenterfaceA
            if let selectedDevice = self.selectedInputDevice {
                self.audioDeviceId = selectedDevice.deviceID
            } else {
                self.audioDeviceId = self.getAudioDeviceByNames(names: AudioDeviceMatcher.defaultInputNames)
            }
            
            if self.audioDeviceId == nil {
                self.logger.log(content: "AudioManager: No suitable audio input device found")
                DispatchQueue.main.async {
                    self.statusMessage = "No suitable audio device found"
                    self.isAudioDeviceConnected = false
                }
                return
            }
            
            let deviceName = self.selectedInputDevice?.name ?? "OpenterfaceA"
            DispatchQueue.main.async {
                self.statusMessage = "Audio device '\(deviceName)' found"
                self.isAudioDeviceConnected = true
            }
            
            // Only start audio session if auto-start is enabled
            if self.autoStartEnabled {
                // If device ID is found, start audio session
                self.startAudioSession()
            }
        }
    }
    
    // Start audio session
    func startAudioSession() {
        // Invalidate any pending delayed start/stop callbacks from a previous session.
        sessionGeneration += 1
        let generation = sessionGeneration
        
        // Quietly stop a previously running engine; a fresh engine is created below.
        if let previousEngine = engine, previousEngine.isRunning {
            previousEngine.stop()
        }
        hasConnectedAudioNodes = false
        
        // Resolve the input device BEFORE creating the engine's input node. The
        // input node binds to whatever the system default input device is at the
        // moment it is first accessed, so switching the default afterwards would
        // leave the engine capturing the old device (e.g. a virtual 44.1 kHz one).
        if audioDeviceId == nil {
            if let selectedDevice = selectedInputDevice {
                audioDeviceId = selectedDevice.deviceID
            } else {
                audioDeviceId = getAudioDeviceByNames(names: AudioDeviceMatcher.defaultInputNames)
            }
        }
        
        guard let deviceID = audioDeviceId else {
            let message = "Cannot access audio device"
            logger.log(content: "Audio session not started: \(message)")
            DispatchQueue.main.async {
                self.statusMessage = message
                self.isAudioPlaying = false
            }
            return
        }
        
        setDefaultAudioInputDevice(deviceID)
        
        // Recreate audio engine to avoid potential state reuse issues
        engine = AVAudioEngine()
        
        // Add delay to ensure device is fully initialized
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self else { return }
            guard self.sessionGeneration == generation else {
                self.logger.log(content: "Audio session start cancelled (superseded by a newer session)")
                return
            }
            
            do {
                // Get input node (microphone) after the default input device has
                // been switched, so the node is created for the Openterface device.
                let inputNode = self.engine.inputNode
                let outputNode = self.engine.outputNode
                
                // Get formats after setting device
                let inputFormat = inputNode.outputFormat(forBus: 0)
                let outputFormat = outputNode.inputFormat(forBus: 0)
                let deviceName = self.selectedInputDevice?.name ?? "audio input device"
                
                self.logger.log(content: "Audio session formats - input: \(inputFormat.sampleRate) Hz, \(inputFormat.channelCount) ch; output: \(outputFormat.sampleRate) Hz, \(outputFormat.channelCount) ch")
                
                // Validate formats
                guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
                    self.failAudioStart("Invalid input format: sample rate \(inputFormat.sampleRate), channels \(inputFormat.channelCount)")
                    return
                }
                
                guard outputFormat.sampleRate > 0 && outputFormat.channelCount > 0 else {
                    self.failAudioStart("Invalid output format: sample rate \(outputFormat.sampleRate), channels \(outputFormat.channelCount)")
                    return
                }
                
                // Check and adapt sample rate
                let format = self.createCompatibleAudioFormat(inputFormat: inputFormat, outputFormat: outputFormat)
                
                // Validate the created format
                guard let validFormat = format,
                      validFormat.sampleRate > 0 && validFormat.channelCount > 0 else {
                    self.failAudioStart("Cannot create compatible audio format")
                    return
                }
                
                // Connect nodes using compatible format.
                // Route through the main mixer so output volume / mute can be applied live.
                self.engine.connect(inputNode, to: self.engine.mainMixerNode, format: validFormat)
                self.hasConnectedAudioNodes = true
                self.engine.mainMixerNode.outputVolume = self.effectiveGain
                self.logger.log(content: "Connected audio nodes successfully (device: \(deviceName), \(validFormat.sampleRate) Hz, \(validFormat.channelCount) ch, volume: \(AudioVolumeControl.displayPercent(self.volumePercent))%, muted: \(self.isMuted))")

                self.engine.prepare()
                try self.engine.start()
                self.logger.log(content: "Audio engine started successfully")
                
                DispatchQueue.main.async {
                    self.statusMessage = "Audio playing..."
                    self.isAudioPlaying = true
                }
            } catch {
                self.logger.log(content: "Error starting audio session: \(error)")
                DispatchQueue.main.async {
                    self.statusMessage = "Error starting audio: \(error.localizedDescription)"
                    self.isAudioPlaying = false
                }
                self.stopAudioSession()
            }
        }
    }
    
    /// Log and report a failed audio start so the reason is visible in the log
    /// window instead of silently staying in a non-playing state.
    private func failAudioStart(_ message: String) {
        logger.log(content: "Audio session failed: \(message)")
        DispatchQueue.main.async {
            self.statusMessage = message
            self.isAudioPlaying = false
        }
    }
    
    // Stop audio session
    func stopAudioSession() {
        // Cancel any pending delayed start callback from the current session.
        sessionGeneration += 1
        
        // Check if engine exists and is running
        guard let engine = engine else {
            logger.log(content: "Audio engine is nil, nothing to stop")
            return
        }
        
        if engine.isRunning {
            // Log the operation
            logger.log(content: "Engine is running, stopping...")
            
            // Stop engine first to avoid errors when disconnecting
            engine.stop()
            logger.log(content: "Engine stopped")
        } else {
            logger.log(content: "Audio engine not running, no need to stop")
        }
        
        // Safely disconnect and reset only if the engine was actually configured
        // (touching inputNode on an unconfigured engine initialises audio hardware
        // and can block the main thread for a noticeable time).
        if hasConnectedAudioNodes {
            let inputNode = engine.inputNode
            engine.disconnectNodeOutput(inputNode)
            engine.reset()
            hasConnectedAudioNodes = false
            logger.log(content: "Audio engine reset")
        }
        
        // Update UI status
        DispatchQueue.main.async {
            self.statusMessage = "Audio stopped"
            self.isAudioPlaying = false
        }
    }
    
    // Create compatible audio format
    private func createCompatibleAudioFormat(inputFormat: AVAudioFormat, outputFormat: AVAudioFormat) -> AVAudioFormat? {
        // Validate input formats
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            logger.log(content: "Invalid input format: sample rate \(inputFormat.sampleRate), channels \(inputFormat.channelCount)")
            return nil
        }
        
        guard outputFormat.sampleRate > 0 && outputFormat.channelCount > 0 else {
            logger.log(content: "Invalid output format: sample rate \(outputFormat.sampleRate), channels \(outputFormat.channelCount)")
            return nil
        }
        
        // If sample rates match, return input format
        if inputFormat.sampleRate == outputFormat.sampleRate {
            logger.log(content: "Sample rates match (\(inputFormat.sampleRate) Hz), using input format")
            return inputFormat
        }
        
        // Try to create new format with matching sample rate
        logger.log(content: "Sample rates differ (input: \(inputFormat.sampleRate) Hz, output: \(outputFormat.sampleRate) Hz), creating compatible format")
        
        let compatibleFormat = AVAudioFormat(
            commonFormat: inputFormat.commonFormat,
            sampleRate: outputFormat.sampleRate,
            channels: min(inputFormat.channelCount, outputFormat.channelCount), // Use minimum channel count
            interleaved: inputFormat.isInterleaved
        )
        
        if let format = compatibleFormat {
            logger.log(content: "Created compatible format: \(format.sampleRate) Hz, \(format.channelCount) channels")
            return format
        } else {
            logger.log(content: "Failed to create compatible format, falling back to output format")
            return outputFormat
        }
    }
    
    // Set current audio device as default input device
    private func setDefaultAudioInputDevice(_ deviceID: AudioDeviceID) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        var targetDeviceID = deviceID
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &targetDeviceID
        )
        
        if status != noErr {
            logger.log(content: "AudioManager: Failed to set default input device \(deviceID), status: \(status)")
        }
    }
    
        // Get audio device by names (supports multiple names, returns first match)
    func getAudioDeviceByNames(names: [String]) -> AudioDeviceID? {
        var propSize: UInt32 = 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        // Get property data size
        var result = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &propSize
        )
        
        guard result == noErr else {
            return nil
        }

        // Calculate device count and prepare array
        let deviceCount = Int(propSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = Array<AudioDeviceID>(repeating: 0, count: deviceCount)

        // Get device IDs
        result = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &propSize,
            &deviceIDs
        )
        
        guard result == noErr else {
            return nil
        }

        // Search for device with matching name from the list (case-insensitive)
        for deviceID in deviceIDs {
            let deviceName = getAudioDeviceName(for: deviceID)
            
            if let deviceName = deviceName, AudioDeviceMatcher.name(deviceName, matchesAnyOf: names) {
                return deviceID
            }
        }

        return nil
    }
    
    // Get audio device name
    private func getAudioDeviceName(for deviceID: AudioDeviceID) -> String? {
        var nameSize = UInt32(MemoryLayout<CFString>.size)
        var nameAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        // Get size of name property
        let result = AudioObjectGetPropertyDataSize(
            deviceID,
            &nameAddress,
            0,
            nil,
            &nameSize
        )
        
        guard result == noErr else {
            return nil
        }

        // Get device name
        var deviceName: Unmanaged<CFString>?
        let nameResult = AudioObjectGetPropertyData(
            deviceID,
            &nameAddress,
            0,
            nil,
            &nameSize,
            &deviceName
        )
        
        guard nameResult == noErr else {
            return nil
        }
        
        return deviceName?.takeRetainedValue() as String?
    }
    
    // Set up audio device change listener
    private func setupAudioDeviceChangeListener() {
        // Prevent multiple listener registrations
        guard !isAudioListenerSetup else {
            logger.log(content: "⏭️ Audio device change listener already set up, skipping duplicate registration")
            return
        }
        
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        
        // Save listener ID for later removal
        self.audioPropertyListenerID = { (numberAddresses, addresses) in
            // CoreAudio invokes this block on its own queue; hop to the main
            // queue so the Timer below is scheduled on a running run loop.
            DispatchQueue.main.async {
                // Debounce: Cancel previous timer and schedule a new one
                self.deviceChangeDebounceTimer?.invalidate()
                
                self.deviceChangeDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { _ in
                    DispatchQueue.main.async {
                        self.handleAudioDeviceListChanged()
                    }
                }
            }
        }
        
        _ = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            nil,
            self.audioPropertyListenerID!
        )
        
        // Mark listener as set up
        isAudioListenerSetup = true
        logger.log(content: "✅ Audio device change listener registered successfully")
    }
    
    /// Handle a (debounced) change of the system audio device list.
    private func handleAudioDeviceListChanged() {
        // Update available devices list
        self.updateAvailableAudioDevices()
        
        // Check if the currently selected device is still available
        if let selectedDevice = self.selectedInputDevice {
            let currentDevice = self.getAudioDeviceByNames(names: [selectedDevice.name])
            
            if currentDevice == nil {
                let wasConnected = self.isAudioDeviceConnected
                self.statusMessage = "Selected audio device '\(selectedDevice.name)' disconnected"
                self.isAudioDeviceConnected = false
                self.audioDeviceId = nil
                self.stopAudioSession()
                if wasConnected {
                    self.logger.log(content: "Audio input device '\(selectedDevice.name)' disconnected")
                }
            } else {
                // Only restart the session when the device really (re)appeared or
                // was replaced (replug gives the device a new AudioDeviceID).
                // Unrelated device list changes must not interrupt playback.
                let needsRestart = self.audioDeviceId == nil
                    || self.audioDeviceId != currentDevice
                self.audioDeviceId = currentDevice
                self.statusMessage = "Audio device '\(selectedDevice.name)' connected"
                self.isAudioDeviceConnected = true
                if needsRestart {
                    self.logger.log(content: "Audio input device '\(selectedDevice.name)' (re)connected, restarting session if enabled")
                    if self.autoStartEnabled {
                        self.stopAudioSession()
                        self.startAudioSession()
                    }
                }
            }
        } else {
            // No device selected, check if Openterface input is available for initial auto-selection
            if self.getAudioDeviceByNames(names: AudioDeviceMatcher.defaultInputNames) != nil {
                if let openterfaceDevice = self.availableInputDevices.first(where: { AudioDeviceMatcher.isOpenterfaceInput($0.name) }) {
                    self.selectedInputDevice = openterfaceDevice
                    self.audioDeviceId = openterfaceDevice.deviceID
                    self.statusMessage = "\(openterfaceDevice.name) device auto-selected"
                    self.isAudioDeviceConnected = true
                    self.logger.log(content: "Auto-selected Openterface audio input '\(openterfaceDevice.name)' as no device was previously selected")
                }
            }
        }
    }
    
    // Clean up all listeners
    private func cleanupListeners() {
        // Remove audio property listener
        if let listenerID = audioPropertyListenerID {
            var propertyAddress = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &propertyAddress,
                nil,
                listenerID
            )
            audioPropertyListenerID = nil
            isAudioListenerSetup = false
            isAudioInitialized = false
        }
    }
    
    // Set audio enabled
    func setAudioEnabled(_ enabled: Bool) {
        // Update auto-start flag
        self.autoStartEnabled = enabled
        
        // Save the preference to UserSettings for persistence
        UserSettings.shared.isAudioEnabled = enabled
        
        logger.log(content: "Audio auto-start set to: \(enabled) and saved to user preferences")
        
        if enabled {
            // If we're enabling audio, start it with the currently selected device
            logger.log(content: "Starting audio session explicitly")
            
            // Use the currently selected device or fall back to OpenterfaceA
            var deviceToUse: AudioDeviceID? = nil
            
            if let selectedDevice = selectedInputDevice {
                deviceToUse = selectedDevice.deviceID
                logger.log(content: "Using selected device: \(selectedDevice.name)")
            } else {
                deviceToUse = self.getAudioDeviceByNames(names: AudioDeviceMatcher.defaultInputNames)
                if deviceToUse != nil {
                    logger.log(content: "No device selected, falling back to OpenterfaceA")
                }
            }
            
            if let deviceID = deviceToUse {
                self.audioDeviceId = deviceID
                startAudioSession()
            } else {
                logger.log(content: "No suitable audio device found")
                prepareAudio()
            }
        } else {
            // If we're disabling audio, stop it
            logger.log(content: "Stopping audio session explicitly")
            stopAudioSession()
        }
    }
    
    // MARK: - Volume / Mute Control

    /// Linear gain currently applied to the output mixer (0...1, mute wins).
    var effectiveGain: Float {
        AudioVolumeControl.gain(volumePercent: volumePercent, isMuted: isMuted)
    }

    /// Set the output volume percentage (0...100). The value is persisted to user
    /// settings and applied live to the running audio engine.
    func setVolumePercent(_ percent: Double) {
        let clamped = AudioVolumeControl.clampPercent(percent)
        guard volumePercent != clamped else { return }
        volumePercent = clamped
        UserSettings.shared.audioVolumePercent = AudioVolumeControl.displayPercent(clamped)
        applyVolumeToEngine()
    }

    /// Mute or unmute the output without stopping the audio stream.
    func setMuted(_ muted: Bool) {
        guard isMuted != muted else { return }
        isMuted = muted
        applyVolumeToEngine()
        logger.log(content: "Audio output \(muted ? "muted" : "unmuted") (volume: \(AudioVolumeControl.displayPercent(volumePercent))%)")
    }

    func toggleMuted() {
        setMuted(!isMuted)
    }

    /// Apply the current volume/mute state to the main mixer node on the main thread.
    private func applyVolumeToEngine() {
        let apply = { [weak self] in
            guard let self = self, let engine = self.engine else { return }
            engine.mainMixerNode.outputVolume = self.effectiveGain
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    // MARK: - Protocol Methods for Input/Output Device Management
    
    /// Select an output audio device (speakers)
    func selectOutputDevice(_ device: AudioDevice) {
        selectedOutputDevice = device
        logger.log(content: "Selected output device: \(device.name)")
        
        // If audio is currently running, restart with the new output device
        if isAudioPlaying {
            stopAudioSession()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.startAudioSession()
            }
        }
    }
}

// MARK: - Audio Volume Helpers

/// Pure volume/mute math and presentation helpers for the audio loopback.
///
/// Mirrors the Rust Openterface KVM Essential behaviour: volume is expressed as
/// a 0...100 percentage (default 80%), the gain is linear, and mute always
/// overrides the stored volume so unmuting restores the previous level.
enum AudioVolumeControl {
    static let defaultPercent: Double = 80.0
    static let range: ClosedRange<Double> = 0...100

    /// Clamp a requested volume percentage into the supported 0...100 range.
    /// Non-finite values (NaN / infinity) fall back to the default percentage.
    static func clampPercent(_ percent: Double) -> Double {
        guard percent.isFinite else { return defaultPercent }
        return min(max(percent, range.lowerBound), range.upperBound)
    }

    /// Whole-percent value persisted in user settings and shown in the UI.
    static func displayPercent(_ percent: Double) -> Int {
        Int(clampPercent(percent).rounded())
    }

    /// Linear mixer gain in 0...1. Mute always wins over the stored volume.
    static func gain(volumePercent: Double, isMuted: Bool) -> Float {
        if isMuted { return 0.0 }
        return Float(clampPercent(volumePercent) / 100.0)
    }

    /// True when the output is currently silent (muted or 0%).
    static func isSilent(volumePercent: Double, isMuted: Bool) -> Bool {
        isMuted || clampPercent(volumePercent) <= 0
    }

    /// SF Symbol matching the current volume / mute state.
    static func speakerSymbolName(volumePercent: Double, isMuted: Bool) -> String {
        let percent = clampPercent(volumePercent)
        if isMuted || percent <= 0 {
            return "speaker.slash.fill"
        } else if percent < 34 {
            return "speaker.wave.1.fill"
        } else if percent < 67 {
            return "speaker.wave.2.fill"
        } else {
            return "speaker.wave.3.fill"
        }
    }
}

/// Case-insensitive matching for the Openterface audio capture device.
///
/// macOS exposes the same hardware under different capitalisations depending
/// on firmware/OS version (for example `OpenterfaceA` vs `openterfaceA`), and
/// KVM Go units report `USB2 Digital Audio`. Exact, case-sensitive comparisons
/// therefore fail to find the device and audio never starts.
enum AudioDeviceMatcher {
    /// Names used as fallbacks when no input device has been selected yet.
    static let defaultInputNames = ["OpenterfaceA", "USB2 Digital Audio"]

    private static func normalize(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// True when the name belongs to an Openterface audio input device.
    static func isOpenterfaceInput(_ name: String) -> Bool {
        let normalized = normalize(name)
        if normalized.isEmpty { return false }
        if normalized.hasPrefix("openterface") { return true }
        return normalized == "usb2 digital audio" || normalized == "usb digital audio"
    }

    /// True when `name` equals any of `candidates` ignoring case/whitespace,
    /// or both refer to the same Openterface input device family.
    static func name(_ name: String, matchesAnyOf candidates: [String]) -> Bool {
        let normalized = normalize(name)
        guard !normalized.isEmpty else { return false }
        for candidate in candidates {
            if normalized == normalize(candidate) { return true }
            if isOpenterfaceInput(candidate) && isOpenterfaceInput(name) { return true }
        }
        return false
    }
}
