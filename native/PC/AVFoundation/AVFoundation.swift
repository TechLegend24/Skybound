// Silent for now: the game's own sound making is shared, and will be fed to the computer's sound system from here.
@_exported import Foundation
@_exported import simd
public let noErr: Int32 = 0
public final class AVAudioFormat { public let sampleRate: Double; public init?(standardFormatWithSampleRate r: Double, channels: UInt32) { sampleRate = r } }
public struct AudioBuffer { public var mData: UnsafeMutableRawPointer?; public var mDataByteSize: UInt32 }
public struct AudioBufferList { public var mNumberBuffers: UInt32; public var mBuffers: AudioBuffer }
public struct UnsafeMutableAudioBufferListPointer: Sequence {
    let list: UnsafeMutablePointer<AudioBufferList>
    public init(_ p: UnsafeMutablePointer<AudioBufferList>) { list = p }
    public func makeIterator() -> IndexingIterator<[AudioBuffer]> { [list.pointee.mBuffers].makeIterator() }
    public var count: Int { 1 }
    public subscript(i: Int) -> AudioBuffer { list.pointee.mBuffers }
}
public class AVAudioNode {}
public final class AVAudioSourceNode: AVAudioNode {
    public typealias Render = (UnsafeMutablePointer<ObjCBool>, UnsafeRawPointer, UInt32, UnsafeMutablePointer<AudioBufferList>) -> Int32
    public init(format: AVAudioFormat, renderBlock: @escaping Render) {}
}
public final class AVAudioEngine {
    public final class Mixer: AVAudioNode { public var outputVolume: Float = 1 }
    public final class Output: AVAudioNode { public func outputFormat(forBus: Int) -> AVAudioFormat { AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)! } }
    public let mainMixerNode = Mixer(), outputNode = Output()
    public var isRunning = false
    public init() {}
    public func attach(_ n: AVAudioNode) {}
    public func detach(_ n: AVAudioNode) {}
    public func connect(_ a: AVAudioNode, to: AVAudioNode, format: AVAudioFormat?) {}
    public func prepare() {}
    public func start() throws {}
    public func stop() {}
    public func pause() {}
}
extension Notification.Name { public static let AVAudioEngineConfigurationChange = Notification.Name("AVAudioEngineConfigurationChange") }
public struct os_unfair_lock_s { let lock = NSLock(); public init() {} }
public func os_unfair_lock_lock(_ l: inout os_unfair_lock_s) { l.lock.lock() }
public func os_unfair_lock_unlock(_ l: inout os_unfair_lock_s) { l.lock.unlock() }
public final class AVSpeechSynthesisVoice { public init?(language: String) {} }
public final class AVSpeechUtterance { public var voice: AVSpeechSynthesisVoice?, rate: Float = 0.5, volume: Float = 1; public init(string: String) {} }
public final class AVSpeechSynthesizer { public enum Boundary { case immediate, word }; public var isSpeaking = false; public init() {}
    public func speak(_ u: AVSpeechUtterance) {}
    @discardableResult public func stopSpeaking(at: Boundary) -> Bool { true } }
