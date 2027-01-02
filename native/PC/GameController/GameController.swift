// No controller is found yet; SDL is meant to fill these in.
@_exported import Foundation
import CoreHaptics
public final class GCControllerButtonInput { public var value: Float = 0 }
public final class GCControllerAxisInput { public var value: Float = 0 }
public final class GCControllerDirectionPad { public let xAxis = GCControllerAxisInput(), yAxis = GCControllerAxisInput(), up = GCControllerButtonInput(), down = GCControllerButtonInput(), left = GCControllerButtonInput(), right = GCControllerButtonInput() }
public final class GCExtendedGamepad {
    public let buttonA = GCControllerButtonInput(), buttonB = GCControllerButtonInput(), buttonX = GCControllerButtonInput(), buttonY = GCControllerButtonInput()
    public let leftShoulder = GCControllerButtonInput(), rightShoulder = GCControllerButtonInput(), leftTrigger = GCControllerButtonInput(), rightTrigger = GCControllerButtonInput()
    public let buttonMenu = GCControllerButtonInput()
    public var buttonOptions: GCControllerButtonInput?, leftThumbstickButton: GCControllerButtonInput?, rightThumbstickButton: GCControllerButtonInput?
    public let dpad = GCControllerDirectionPad(), leftThumbstick = GCControllerDirectionPad(), rightThumbstick = GCControllerDirectionPad()
}
public enum GCHapticsLocality { case `default` }
public final class GCDeviceHaptics { public func createEngine(withLocality: GCHapticsLocality) -> CHHapticEngine? { nil } }
public final class GCController: NSObject {
    public var extendedGamepad: GCExtendedGamepad?, haptics: GCDeviceHaptics?
    public static func controllers() -> [GCController] { [] }
    public static var current: GCController? { nil }
}
