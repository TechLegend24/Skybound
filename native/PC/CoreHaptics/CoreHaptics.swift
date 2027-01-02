@_exported import Foundation
public let CHHapticTimeImmediate = 0.0
public struct CHHapticEvent { public enum EventType { case hapticContinuous }; public init(eventType: EventType, parameters: [CHHapticEventParameter], relativeTime: Double, duration: Double) {} }
public struct CHHapticEventParameter { public enum ID { case hapticIntensity, hapticSharpness }; public init(parameterID: ID, value: Float) {} }
public struct CHHapticDynamicParameter {}
public struct CHHapticPattern { public init(events: [CHHapticEvent], parameters: [CHHapticDynamicParameter]) throws {} }
public final class CHHapticPatternPlayer { public func start(atTime: Double) throws {}; public func stop(atTime: Double) throws {} }
public final class CHHapticEngine {
    public func start(completionHandler: @escaping (Error?) -> Void) {}
    public func makePlayer(with: CHHapticPattern) throws -> CHHapticPatternPlayer { CHHapticPatternPlayer() }
    public func stop() {}
}
