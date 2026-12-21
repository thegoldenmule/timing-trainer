import Foundation

public enum PortType: String, Codable, Hashable, Sendable {
    case builtInSpeaker, builtInReceiver, builtInMic, headphones, headsetMic
    case bluetoothA2DP, bluetoothHFP, bluetoothLE, usb, airPlay, other

    public var isBluetooth: Bool { self == .bluetoothA2DP || self == .bluetoothHFP || self == .bluetoothLE }
}

public struct PortInfo: Codable, Hashable, Sendable {
    public var type: PortType
    public var uid: String
    public var name: String
    public init(type: PortType, uid: String, name: String) {
        self.type = type
        self.uid = uid
        self.name = name
    }
}

/// What the audio session reports after activation.
public struct AudioRouteInfo: Codable, Hashable, Sendable {
    public var outputPort: PortInfo
    public var inputPort: PortInfo
    public var sampleRate: Double
    public var ioBufferDuration: Double
    public var reportedOutputLatency: Double
    public var reportedInputLatency: Double
    public init(outputPort: PortInfo, inputPort: PortInfo, sampleRate: Double, ioBufferDuration: Double,
                reportedOutputLatency: Double, reportedInputLatency: Double) {
        self.outputPort = outputPort
        self.inputPort = inputPort
        self.sampleRate = sampleRate
        self.ioBufferDuration = ioBufferDuration
        self.reportedOutputLatency = reportedOutputLatency
        self.reportedInputLatency = reportedInputLatency
    }

    public var key: RouteKey { RouteKey(self) }
    /// Built-in speaker plus built-in mic: the click can be heard by the mic.
    public var supportsLoopback: Bool { outputPort.type == .builtInSpeaker && inputPort.type == .builtInMic }
    public var isBluetoothOutput: Bool { outputPort.type.isBluetooth }
}

/// Identifies a route for calibration storage. Buffer duration is deliberately
/// not part of the key; it is checked when a record is used.
public struct RouteKey: Codable, Hashable, Sendable, CustomStringConvertible {
    public var outputType: PortType
    public var outputUID: String
    public var inputType: PortType
    public var inputUID: String
    public var sampleRate: Int

    public init(_ r: AudioRouteInfo) {
        outputType = r.outputPort.type
        outputUID = r.outputPort.uid
        inputType = r.inputPort.type
        inputUID = r.inputPort.uid
        sampleRate = Int(r.sampleRate.rounded())
    }

    public var description: String { "\(outputType.rawValue):\(outputUID)|\(inputType.rawValue):\(inputUID)@\(sampleRate)" }
}
