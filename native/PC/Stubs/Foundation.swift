// Names that Apple's Foundation has and the one on Linux and Windows lacks or spells differently.
import Foundation
import FoundationNetworking

extension URLCache {
    convenience init(memoryCapacity: Int, diskCapacity: Int, directory: URL?) { self.init(memoryCapacity: memoryCapacity, diskCapacity: diskCapacity, diskPath: directory?.path) }
}
extension URLResourceKey { static var volumeAvailableCapacityForImportantUsageKey: URLResourceKey { .volumeAvailableCapacityKey } }
extension URLResourceValues { var volumeAvailableCapacityForImportantUsage: Int64? { volumeAvailableCapacity.map(Int64.init) } }
