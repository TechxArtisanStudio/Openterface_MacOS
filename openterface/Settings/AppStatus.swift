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
import AppKit

private var logger: LoggerProtocol = DependencyContainer.shared.resolve(LoggerProtocol.self)

// Enum to represent different video chipset types
enum VideoChipsetType {
    case ms2109    // MS2019 VID with MS2109 PID
    case ms2109s    // MS2019 VID with MS2109S PID
    case ms2130s    // MS2130S VID with MS2130S PID
    case unknown   // No video chipset detected or unknown type
}

// Enum to represent different control chipset types
enum ControlChipsetType {
    case ch9329    // WCH VID with CH9329 PID
    case ch32v208  // WCH VID with CH32V208 PID
    case unknown   // No control chipset detected or unknown type
}

// SD card direction for CH32V208 control chipset
enum SDCardDirection {
    case unknown
    case host
    case target
}

enum ProtocolSessionState {
    case idle
    case switching
    case connecting
    case connected
    case error
}

struct AppStatus {
    // Flags to track the currently connected chipset types
    static var videoChipsetType: VideoChipsetType = .unknown
    static var controlChipsetType: ControlChipsetType = .unknown
    
    // Firmware operations state
    static var isFirmwareFlashing: Bool = false

    // Available control chipsets for selection
    static var availableControlChipsets: [ControlChipsetType] = []

    static var isMouseInView: Bool = true
    static var isFouceWindow: Bool = true
    static var activeConnectionProtocol: ConnectionProtocolMode = UserSettings.shared.connectionProtocolMode
    static var protocolSessionState: ProtocolSessionState = .idle
    static var protocolLastErrorMessage: String = ""
    static var isHDMIConnected: Bool = false
    static var isMouseEdge: Bool = false
    static var isCursorHidden: Bool = false
    static var isExit: Bool = false
    static var isLogMode: Bool = false
    static var isAreaOCRing: Bool = false
    static var showInputOverlay: Bool = false
    static var showAppInfoOverlay: Bool = false
    static var showActiveVideoRect: Bool = false
    static var showParallelOverlay: Bool = false
    static var showGuideOverlay: Bool = false
    static var guideHighlightRectNormalized: CGRect = .zero
    static var showAIClickOverlay: Bool = false
    static var aiClickPointNormalized: CGPoint = CGPoint(x: 0.5, y: 0.5)
    static var aiClickOverlayToken: UUID = UUID()
    
    //Following two status check the CTS flipping status for Mini-KVM
    static var isKeyboardConnected: Bool? = false
    static var isMouseConnected: Bool? = false
    
    //This result come from HID info return status
    static var isTargetConnected: Bool = false
    
    static var isSwitchToHost: Bool?
    
    static var hidReadResolusion = (width: 0, height: 0)
    static var hidReadFps:Float = 0.0
    static var hidReadPixelClock: UInt32 = 0
    
    static var hidInputHTotal: UInt32 = 0
    static var hidInputVTotal: UInt32 = 0
    static var hidInputHst: UInt32 = 0
    static var hidInputVst: UInt32 = 0
    static var hidInputHsyncWidth: UInt32 = 0
    static var hidInputVsyncWidth: UInt32 = 0

    static var chipVersion: Int8 = 0
    static var firmwareVersion: UInt8 = 0

    static var isControlChipsetReady: Bool = false
    static var isNumLockOn: Bool = false
    static var isCapLockOn: Bool = false
    // Host machine Caps Lock state
    static var isHostCapLockOn: Bool = false
    static var isScrollOn: Bool = false
    static var switchToTarget: Bool = false
    
    static var videoFirmwareVersion: String = ""
    static var hasHdmiSignal: Bool?
    
    static var isAudioEnabled: Bool = UserSettings.shared.isAudioEnabled
    
    static var eventHandler: Any?
    static var currentView: CGRect = CGRect(x:0,y:0,width:0,height:0)
    static var currentWindow: NSRect = NSRect(x:0,y:0,width:0,height:0)
    static var videoDimensions: CGSize = CGSize(width: 0, height: 0)
    static var activeVideoRect: CGRect = CGRect(x: 0, y: 0, width: 0, height: 0)
    
    static var USBDevices: [USBDeviceInfo] = []
    static var groupOpenterfaceDevices: [[USBDeviceInfo]] = []
    static var isMatchVideoDevice: Bool = false
    static var isHIDOpen: Bool?

    // USB speed tracking for dynamic frame rate adaptation
    static var currentUSBSpeed: Int = 2  // Default to USB 2.0 (High Speed)

    // Computed properties for USB capability detection
    static var isUSB3Capable: Bool {
        return currentUSBSpeed >= 3  // 3 = SuperSpeed (USB 3.0), 4-5 = SuperSpeed+
    }

    // Dynamic max frame rate based on USB speed
    static var maxSupportedFrameRate: Float {
        return 60.0
    }

    // Threshold for high frame rate detection (used for bandwidth mismatch warning)
    static let highFrameRateThreshold: Float = 65.0

    // Video and Control Chip USB Device Info
    static var videoChipDevice: USBDeviceInfo?
    static var controlChipDevice: USBDeviceInfo?
    static let logFileName: String = "openterface.log"
    static let aiTraceLogFileName: String = "openterface-ai-trace.log"
    
    static var serialPortName: String = "N/A"
    static var serialPortBaudRate: Int = 0

    static var remoteEndpointHost: String = ""
    static var remoteEndpointPort: Int = 0
    static var remoteRxBytesTotal: UInt64 = 0
    static var remoteTxBytesTotal: UInt64 = 0
    static var remoteCompressionLabel: String = ""
    static var remoteFramebufferWidth: Int = 0
    static var remoteFramebufferHeight: Int = 0
    static var remoteFramesPerSecond: Double = 0
    static var remoteBandwidthMBps: Double = 0
    
    static var isUSBSwitchConnectToTarget: Bool = true
    static var isHardwareSwitchOn: Bool = false {
        didSet {
            if oldValue != isHardwareSwitchOn {
                // Code to be executed when the value changes
                handleHardwareSwitchChange()
            }
        }
    }

    // Current SD card direction reported by CH32V208 control chipset
    static var sdCardDirection: SDCardDirection = .unknown
    
    static var isSoftwareSwitchOn: Bool = false {
        didSet {
            if oldValue != isSoftwareSwitchOn {
                // Code to be executed when the value changes
                handleSoftwareSwitchChange()
            }
        }
    }
    

    static func handleHardwareSwitchChange() {
        if isHardwareSwitchOn {
            if isSoftwareSwitchOn != isHardwareSwitchOn {
                isSoftwareSwitchOn = isHardwareSwitchOn
                AppStatus.switchToTarget = isHardwareSwitchOn
            }
        } else {
            if isSoftwareSwitchOn != isHardwareSwitchOn {
                isSoftwareSwitchOn = isHardwareSwitchOn
                AppStatus.switchToTarget = isHardwareSwitchOn
            }
        }
    }
    
    static func handleSoftwareSwitchChange() {
        if isSoftwareSwitchOn {
            logger.log(content: "Software switch toggled: Switching to Target device mode")

        } else {
            logger.log(content: "Software switch toggled: Switching to Host device mode")
        }
    }

    static func resetRemoteNetworkStats(host: String, port: Int) {
        remoteEndpointHost = host
        remoteEndpointPort = port
        remoteRxBytesTotal = 0
        remoteTxBytesTotal = 0
        remoteCompressionLabel = ""
        remoteFramebufferWidth = 0
        remoteFramebufferHeight = 0
        remoteFramesPerSecond = 0
        remoteBandwidthMBps = 0
    }

    static func addRemoteRxBytes(_ count: Int) {
        guard count > 0 else { return }
        remoteRxBytesTotal &+= UInt64(count)
    }

    static func addRemoteTxBytes(_ count: Int) {
        guard count > 0 else { return }
        remoteTxBytesTotal &+= UInt64(count)
    }

    static func setRemoteCompressionLabel(_ label: String) {
        remoteCompressionLabel = label
    }

    static func setRemoteFramebufferSize(width: Int, height: Int) {
        let didChange = remoteFramebufferWidth != width || remoteFramebufferHeight != height
        remoteFramebufferWidth = width
        remoteFramebufferHeight = height
        guard didChange else { return }

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .updateWindowSize, object: nil)
        }
    }

    static func setRemotePerformanceStats(fps: Double, bandwidthMBps: Double) {
        remoteFramesPerSecond = fps
        remoteBandwidthMBps = bandwidthMBps
    }
}


struct USBDeviceInfo {
    let productName: String
    let manufacturer: String
    let vendorID: Int
    let productID: Int
    let locationID: String
    let speed: String
}
