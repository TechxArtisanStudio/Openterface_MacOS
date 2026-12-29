import SwiftUI
import CoreAudio

// A short platform label (e.g. "Win", "Linux") in a rounded-rectangle border.
private struct TargetOSLogoView: View {
    let system: ChatTargetSystem
    var size: CGFloat = 16

    private var label: String {
        switch system {
        case .macOS:   return "Mac"
        case .windows: return "Win"
        case .linux:   return "Linux"
        case .iPhone:  return "iOS"
        case .iPad:    return "iPadOS"
        case .android: return "Android"
        }
    }

    var body: some View {
        Text(label)
            .font(.system(size: size * 0.55, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, size * 0.25)
            .padding(.vertical,   size * 0.1)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.3)
                    .stroke(Color.primary.opacity(0.55), lineWidth: 1)
            )
            .accessibilityLabel(system.displayName)
    }
}


struct ToolbarContentView: ToolbarContent {
    // Bindings and values provided by the parent App
    @Binding var showButtons: Bool
    @Binding var switchToTarget: Bool

    var isAudioEnabled: Bool
    var canTakePicture: Bool
    var canRecordVideo: Bool
    var isRecording: Bool
    var hasHdmiSignal: Bool?
    var isKeyboardConnected: Bool?
    var isMouseConnected: Bool?
    var isMouseLoopRunning: Bool

    var resolutionWidth: String
    var resolutionHeight: String
    var fps: String
    var pixelClock: String

    var serialPortName: String
    @Binding var serialPortBaudRate: Int


    // observe the shared serial manager directly so we track configuration state
    @ObservedObject private var concreteSerialPortMgr: SerialPortManager = SerialPortManager.shared
    @ObservedObject private var serialPortStatus: SerialPortStatus = .shared
    @ObservedObject private var userSettings: UserSettings = .shared
    @ObservedObject private var concreteAudioManager: AudioManager = .shared

    // Action callbacks
    var handleSwitchToggle: (Bool) -> Void
    var toggleAudio: (Bool) -> Void
    var showAspectRatioSelection: () -> Void
    var showUSBDevices: () -> Void

    // popover state for baud menu
    @State private var showBaudPopover = false

    // popover state for macro panel
    @State private var showMacrosPopover = false

    // popover state for audio control (volume / mute / devices)
    @State private var showAudioPopover = false

    // hover state for each selection button
    @State private var hovering9600 = false
    @State private var hovering115200 = false
    @State private var isAwaitingControlChipsetReady = false

    // Resolve dependencies directly when needed
    private var floatingKeyboardManager: FloatingKeyboardManagerProtocol { DependencyContainer.shared.resolve(FloatingKeyboardManagerProtocol.self) }
    private var audioManager: AudioManagerProtocol { DependencyContainer.shared.resolve(AudioManagerProtocol.self) }
    private var cameraManager: CameraManagerProtocol { DependencyContainer.shared.resolve(CameraManagerProtocol.self) }
    private var serialPortManager: SerialPortManagerProtocol { DependencyContainer.shared.resolve(SerialPortManagerProtocol.self) }
    private var mouseManager: MouseManagerProtocol { DependencyContainer.shared.resolve(MouseManagerProtocol.self) }
    private var chatWindowManager: ChatWindowManagerProtocol { DependencyContainer.shared.resolve(ChatWindowManagerProtocol.self) }
    private var logger: LoggerProtocol { DependencyContainer.shared.resolve(LoggerProtocol.self) }
    private var shouldShowHardwareToggle: Bool { UserSettings.shared.connectionProtocolMode == .kvm }
    private var isShowingBaudrateTransition: Bool { isAwaitingControlChipsetReady }

    private var audioToolbarSymbolName: String {
        guard isAudioEnabled else { return "speaker.slash.fill" }
        return AudioVolumeControl.speakerSymbolName(
            volumePercent: concreteAudioManager.volumePercent,
            isMuted: concreteAudioManager.isMuted
        )
    }

    private var audioToolbarColor: Color {
        guard isAudioEnabled else { return .red }
        if AudioVolumeControl.isSilent(
            volumePercent: concreteAudioManager.volumePercent,
            isMuted: concreteAudioManager.isMuted
        ) {
            return .orange
        }
        return .green
    }

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Button {
                logger.log(content: "🎹 Floating keyboard button pressed")
                floatingKeyboardManager.showFloatingKeysWindow()
            } label: {
                Image(systemName: showButtons ? "keyboard" : "keyboard.chevron.compact.down.fill")
            }

            Button {
                chatWindowManager.toggleChatWindow()
            } label: {
                Image(systemName: UserSettings.shared.isChatWindowVisible ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
            }
            .help(UserSettings.shared.isChatWindowVisible ? "Hide companion chat" : "Show companion chat")

            Button {
                showMacrosPopover.toggle()
            } label: {
                Image(systemName: "keyboard.badge.ellipsis")
            }
            .help("Keyboard Macros")
            .popover(isPresented: $showMacrosPopover) {
                MacroPanelView()
            }

            LockIndicatorsView()

            Button(action: {}) {
                Image(systemName: "poweron") // spacer
            }
            .disabled(true)
            .buttonStyle(PlainButtonStyle())

            Button {
                showAudioPopover.toggle()
            } label: {
                Image(systemName: audioToolbarSymbolName)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 16, height: 16)
                    .foregroundColor(audioToolbarColor)
            }
            .help("Audio: \(concreteAudioManager.statusMessage)")
            .popover(isPresented: $showAudioPopover, arrowEdge: .bottom) {
                AudioControlPopover(
                    isAudioEnabled: isAudioEnabled,
                    toggleAudio: toggleAudio,
                    audioManager: concreteAudioManager
                )
            }

            Button {
                cameraManager.takePicture()
            } label: {
                Image(systemName: "camera.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 16, height: 16)
                    .foregroundColor(canTakePicture ? .blue : .gray)
            }
            .help("Take Picture")
            .disabled(!canTakePicture)

            Button {
                if isRecording {
                    cameraManager.stopVideoRecording()
                } else {
                    cameraManager.startVideoRecording()
                }
            } label: {
                Image(systemName: isRecording ? "record.circle.fill" : "record.circle")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 16, height: 16)
                    .foregroundColor(isRecording ? .red : (canRecordVideo ? .blue : .gray))
            }
            .help(canRecordVideo || isRecording ? (isRecording ? "Stop Recording" : "Start Video Recording") : "Video recording is unavailable until a live frame is available")
            .disabled(!canRecordVideo && !isRecording)

            Button(action: {
                showAspectRatioSelection()
            }) {
                Image(systemName: "display")
                    .resizable()
                    .frame(width: 14, height: 14)
                    .foregroundColor(colorForConnectionStatus(hasHdmiSignal))
            }
            .help("Click to view Target Aspect Ratio...")
        }

        ToolbarItem(placement: .automatic) {
            Menu {
                ForEach(ChatTargetSystem.allCases) { system in
                    Button {
                        userSettings.chatTargetSystem = system
                        // Auto-switch keyboard layout to match the target OS.
                        switch system {
                        case .windows:
                            userSettings.keyboardLayout = .windows
                        case .linux:
                            userSettings.keyboardLayout = .linux
                        case .macOS, .iPhone, .iPad, .android:
                            userSettings.keyboardLayout = .mac
                        }
                    } label: {
                        HStack(spacing: 6) {
                            TargetOSLogoView(system: system)
                            Text(system.displayName)
                            if system == userSettings.chatTargetSystem {
                                Text("✓")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            } label: {
                TargetOSLogoView(system: userSettings.chatTargetSystem)
            }
            .help("Target OS: \(userSettings.chatTargetSystem.displayName)")
        }

        ToolbarItem(placement: .primaryAction) {
            let connectionMode = UserSettings.shared.connectionProtocolMode
            ResolutionView(
                width: resolutionWidth,
                height: resolutionHeight,
                fps: fps,
                helpText: connectionMode == .kvm
                    ? "Input Resolution: \(resolutionWidth)x\(resolutionHeight)\n" +
                        "Capture Resolution: \(Int(AppStatus.videoDimensions.width))x\(Int(AppStatus.videoDimensions.height))\n" +
                        "Refresh Rate: \(fps) Hz\n" +
                        "Pixel Clock: \(pixelClock) MHz\n" +
                        "HTotal: \(AppStatus.hidInputHTotal)\n" +
                        "VTotal: \(AppStatus.hidInputVTotal)\n" +
                        "Hst: \(AppStatus.hidInputHst)\n" +
                        "Vst: \(AppStatus.hidInputVst)\n" +
                        "Hsync Width: \(AppStatus.hidInputHsyncWidth)\n" +
                        "Vsync Width: \(AppStatus.hidInputVsyncWidth)"
                    : "Remote Resolution: \(resolutionWidth)x\(resolutionHeight)\n" +
                        "Remote Refresh Rate: \(fps) Hz\n" +
                        "Compression: \(AppStatus.remoteCompressionLabel.isEmpty ? "Unknown" : AppStatus.remoteCompressionLabel)\n" +
                        String(format: "Remote Bandwidth: %.2f MB/s", AppStatus.remoteBandwidthMBps)
            )
        }

        ToolbarItem(placement: .automatic) {
            if shouldShowHardwareToggle {
                Button(action: {
                    showUSBDevices()
                }) {
                    HStack {
                        if isShowingBaudrateTransition {
                            ProgressView()
                                .controlSize(.small)
                                .frame(width: 16, height: 12)
                            ProgressView()
                                .controlSize(.small)
                                .frame(width: 14, height: 12)
                        } else {
                            Image(systemName: "keyboard.fill")
                                .resizable()
                                .frame(width: 16, height: 12)
                                .foregroundColor(colorForConnectionStatus(isKeyboardConnected))
                            Image(systemName: isMouseLoopRunning ? "cursor.rays" : "computermouse.fill")
                                .resizable()
                                .frame(width: isMouseLoopRunning ? 14 : 10, height: 12)
                                .foregroundColor(colorForConnectionStatus(isMouseConnected))
                        }
                    }
                }
                .onChange(of: serialPortStatus.isControlChipsetReady) { isReady in
                    if isAwaitingControlChipsetReady && isReady {
                        isAwaitingControlChipsetReady = false
                    }
                }
                .help(
                    isShowingBaudrateTransition
                    ? """
                    Updating serial baudrate...

                    Keyboard and mouse will reconnect automatically when the control chipset is ready.
                    """
                    : """
                    KeyBoard: \(
                        isKeyboardConnected == true ? "Connected" :
                        isKeyboardConnected == false ? "Not found" : "Unknown"
                    )
                    Mouse: \(
                        isMouseConnected == true ? "Connected" :
                        isMouseConnected == false ? "Not found" : "Unknown"
                    )

                    Click to view USB device details
                    """
                )
            }
        }

        ToolbarItem(placement: .automatic) {
            // use the shared manager we’re observing
            let serialPortMgr = concreteSerialPortMgr
            let connectionMode = UserSettings.shared.connectionProtocolMode

            // determine display values directly from bindings
            let displayName = serialPortName
            let displayBaud = serialPortBaudRate

            if connectionMode == .kvm {
                Button {
                    showBaudPopover = true
                } label: {
                    SerialInfoView(portName: displayName,
                                   baudRate: displayBaud,
                                   processingHz: UserSettings.shared.mouseEventThrottleHz)
                        .frame(width: 140, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .buttonStyle(PlainButtonStyle())
                .popover(isPresented: $showBaudPopover) {
                        VStack(spacing: 8) {
                            Button("9600 bps") {
                                logger.log(content: "Serial baudrate popover: user chose 9600")
                                isAwaitingControlChipsetReady = true
                                serialPortMgr.resetDeviceToBaudrate(9600)
                                showBaudPopover = false
                            }
                            .onHover { hovering9600 = $0 }
                            .shadow(color: .black.opacity(hovering9600 ? 0.25 : 0), radius: hovering9600 ? 8 : 0, x: 0, y: 2)

                            Button("115200 bps") {
                                logger.log(content: "Serial baudrate popover: user chose 115200")
                                isAwaitingControlChipsetReady = true
                                serialPortMgr.resetDeviceToBaudrate(115200)
                                showBaudPopover = false
                            }
                            .onHover { hovering115200 = $0 }
                            .shadow(color: .black.opacity(hovering115200 ? 0.25 : 0), radius: hovering115200 ? 8 : 0, x: 0, y: 2)
                        }
                        .padding(8)
                    }
                    .disabled(serialPortMgr.isConfiguring)
            } else {
                RemoteInfoView(protocolMode: connectionMode)
                    .frame(width: 190, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        ToolbarItem(placement: .automatic) {
            if shouldShowHardwareToggle {
                Button(action: {}) {
                    Image(systemName: "poweron") // spacer
                }
                .disabled(true)
                .buttonStyle(PlainButtonStyle())
            }
        }

        ToolbarItemGroup(placement: .automatic) {
            if shouldShowHardwareToggle {
                Toggle(isOn: $switchToTarget) {
                    HStack {
                        Image(switchToTarget ? "Target_icon" : "Host_icon")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 20, height: 15)
                        Text(switchToTarget ? "Target" : "Host")
                    }
                }
                .toggleStyle(SwitchToggleStyle(width: 30, height: 16))
                .onChange(of: switchToTarget) { newValue in
                    handleSwitchToggle(newValue)
                }
            }
        }
    }

    func colorForConnectionStatus(_ isConnected: Bool?) -> Color {
        switch isConnected {
        case .some(true):
            return Color(red: 124 / 255.0, green: 205 / 255.0, blue: 124 / 255.0)
        case .some(false):
            return .orange
        case .none:
            return .gray
        }
    }
}

// MARK: - Audio Control Popover (mirrors the Essential audio popover)
struct AudioControlPopover: View {
    let isAudioEnabled: Bool
    let toggleAudio: (Bool) -> Void
    @ObservedObject var audioManager: AudioManager

    private var statusLabel: String {
        if !isAudioEnabled { return "Disabled" }
        if audioManager.isMuted { return "Muted" }
        if !audioManager.isAudioDeviceConnected { return "No device" }
        return audioManager.isAudioPlaying ? "Playing" : "Idle"
    }

    private var statusColor: Color {
        if !isAudioEnabled { return .secondary }
        if audioManager.isMuted { return .orange }
        if !audioManager.isAudioDeviceConnected { return .orange }
        return audioManager.isAudioPlaying ? .green : .secondary
    }

    private var isSilent: Bool {
        AudioVolumeControl.isSilent(
            volumePercent: audioManager.volumePercent,
            isMuted: audioManager.isMuted
        ) || !isAudioEnabled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header: title + status pill (matches the Rust popover)
            HStack(spacing: 8) {
                Text("Audio")
                    .font(.headline)
                Spacer()
                Text(statusLabel)
                    .font(.caption.weight(.medium))
                    .foregroundColor(statusColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(statusColor.opacity(0.15))
                    )
            }

            Toggle("Enable audio streaming", isOn: Binding(
                get: { isAudioEnabled },
                set: { toggleAudio($0) }
            ))

            Divider()

            // Volume row
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: AudioVolumeControl.speakerSymbolName(
                        volumePercent: audioManager.volumePercent,
                        isMuted: audioManager.isMuted || !isAudioEnabled
                    ))
                    .foregroundColor(isSilent ? .orange : .secondary)
                    .frame(width: 18)

                    Text("Volume")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Slider(
                        value: Binding(
                            get: { audioManager.volumePercent },
                            set: { audioManager.setVolumePercent($0) }
                        ),
                        in: AudioVolumeControl.range,
                        step: 1
                    )
                    .help("Audio volume")

                    Text("\(AudioVolumeControl.displayPercent(audioManager.volumePercent))%")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }

                HStack(spacing: 8) {
                    Button(audioManager.isMuted ? "Unmute" : "Mute") {
                        audioManager.setMuted(!audioManager.isMuted)
                    }
                    .disabled(!isAudioEnabled)
                    .help(audioManager.isMuted ? "Unmute audio output" : "Mute audio output")

                    if audioManager.isMuted {
                        Label("Muted", systemImage: "speaker.slash.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    } else if isAudioEnabled && !audioManager.isAudioPlaying {
                        Text(audioManager.statusMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }

            Divider()

            // Input / output device selection
            VStack(alignment: .leading, spacing: 6) {
                Text("Microphone (Input)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if audioManager.availableInputDevices.isEmpty {
                    Text("No input devices available")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Picker("Microphone", selection: Binding<AudioDeviceID?>(
                        get: { audioManager.selectedInputDevice?.deviceID },
                        set: { id in
                            guard let id = id,
                                  let device = audioManager.availableInputDevices.first(where: { $0.deviceID == id }) else { return }
                            audioManager.selectInputDevice(device)
                        }
                    )) {
                        ForEach(audioManager.availableInputDevices) { device in
                            Text(device.name).tag(Optional(device.deviceID))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }

                Text("Speakers (Output)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                if audioManager.availableOutputDevices.isEmpty {
                    Text("No output devices available")
                        .font(.caption)
                        .foregroundColor(.secondary)
                } else {
                    Picker("Speakers", selection: Binding<AudioDeviceID?>(
                        get: { audioManager.selectedOutputDevice?.deviceID },
                        set: { id in
                            guard let id = id,
                                  let device = audioManager.availableOutputDevices.first(where: { $0.deviceID == id }) else { return }
                            audioManager.selectOutputDevice(device)
                        }
                    )) {
                        ForEach(audioManager.availableOutputDevices) { device in
                            Text(device.name).tag(Optional(device.deviceID))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }

                Button("Refresh Audio Devices") {
                    audioManager.updateAvailableAudioDevices()
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}

// MARK: - ViewModifier wrapper
// Using a ViewModifier gives the compiler a concrete type context so it can
// unambiguously pick the ToolbarContent-based toolbar(content:) overload.
struct AppToolbarModifier: ViewModifier {
    @Binding var showButtons: Bool
    @Binding var switchToTarget: Bool
    var isAudioEnabled: Bool
    var canTakePicture: Bool
    var canRecordVideo: Bool
    var isRecording: Bool
    var hasHdmiSignal: Bool?
    var isKeyboardConnected: Bool?
    var isMouseConnected: Bool?
    var isMouseLoopRunning: Bool
    var resolutionWidth: String
    var resolutionHeight: String
    var fps: String
    var pixelClock: String
    var serialPortName: String
    @Binding var serialPortBaudRate: Int
    var handleSwitchToggle: (Bool) -> Void
    var toggleAudio: (Bool) -> Void
    var showAspectRatioSelection: () -> Void
    var showUSBDevices: () -> Void

    func body(content: Content) -> some View {
        content.toolbar {
            ToolbarContentView(
                showButtons: $showButtons,
                switchToTarget: $switchToTarget,
                isAudioEnabled: isAudioEnabled,
                canTakePicture: canTakePicture,
                canRecordVideo: canRecordVideo,
                isRecording: isRecording,
                hasHdmiSignal: hasHdmiSignal,
                isKeyboardConnected: isKeyboardConnected,
                isMouseConnected: isMouseConnected,
                isMouseLoopRunning: isMouseLoopRunning,
                resolutionWidth: resolutionWidth,
                resolutionHeight: resolutionHeight,
                fps: fps,
                pixelClock: pixelClock,
                serialPortName: serialPortName,
                serialPortBaudRate: $serialPortBaudRate,
                handleSwitchToggle: handleSwitchToggle,
                toggleAudio: toggleAudio,
                showAspectRatioSelection: showAspectRatioSelection,
                showUSBDevices: showUSBDevices
            )
        }
    }
}

struct ToolbarContentView_Previews: PreviewProvider {
    static var previews: some View {
        // Wrap the ToolbarContent in a real View for previews
        EmptyView()
            .toolbar {
                ToolbarContentView(
                    showButtons: .constant(false),
                    switchToTarget: .constant(false),
                    isAudioEnabled: true,
                    canTakePicture: false,
                    canRecordVideo: false,
                    isRecording: false,
                    hasHdmiSignal: nil,
                    isKeyboardConnected: nil,
                    isMouseConnected: nil,
                    isMouseLoopRunning: false,
                    resolutionWidth: "-",
                    resolutionHeight: "-",
                    fps: "-",
                    pixelClock: "0.00",
                    serialPortName: "N/A",
                    serialPortBaudRate: .constant(0),
                    handleSwitchToggle: { _ in },
                    toggleAudio: { _ in },
                    showAspectRatioSelection: {},
                    showUSBDevices: {}
                )
            }
    }
}
