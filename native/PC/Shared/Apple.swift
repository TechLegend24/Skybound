// Small calls that only Apple's systems have, for Linux and Windows.
import Foundation
#if os(Windows)
import WinSDK

let CLOCK_THREAD_CPUTIME_ID: Int32 = 3
/// How long this thread has run, in nanoseconds.
func clock_gettime_nsec_np(_ clock: Int32) -> UInt64 {
    var made = FILETIME(), ended = FILETIME(), system = FILETIME(), own = FILETIME()
    guard GetThreadTimes(GetCurrentThread(), &made, &ended, &system, &own) else { return 0 }
    func ticks(_ t: FILETIME) -> UInt64 { UInt64(t.dwHighDateTime) << 32 | UInt64(t.dwLowDateTime) }
    return (ticks(system) + ticks(own)) * 100
}
#elseif os(Linux)
func clock_gettime_nsec_np(_ clock: clockid_t) -> UInt64 {
    var t = timespec(); clock_gettime(clock, &t)
    return UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_nsec)
}
#endif
