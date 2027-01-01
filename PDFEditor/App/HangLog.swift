#if DEBUG
import Foundation
import Darwin

/// Screen tests only (`-hangLog`): when the main thread gives no answer for 8 seconds, writes where it stands
/// to /tmp of the test Mac. The thread is asked with a signal, so nothing outside has to stop the app.
enum HangLog {
    private static var file: Int32 = -1
    private static var answered = true
    private static let lock = NSLock()

    static func startIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains("-hangLog"), file < 0 else { return }
        file = open("/tmp/pdfeditor-hang.txt", O_WRONLY | O_CREAT | O_APPEND, 0o644)
        guard file >= 0 else { return }
        let main = pthread_self()
        let mainPort = pthread_mach_thread_np(main)
        signal(SIGUSR2) { _ in
            var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 128)
            let count = backtrace(&frames, 128)
            backtrace_symbols_fd(&frames, count, HangLog.file)
        }
        write("START \(Date())\n")
        Thread.detachNewThread {
            var waited = 0
            while true {
                set(false)
                DispatchQueue.main.async { set(true) }
                Thread.sleep(forTimeInterval: 4)
                if get() {
                    if waited >= 2 { write("ANSWERS AGAIN after about \(waited * 4) s, \(Date())\n") }
                    waited = 0
                    continue
                }
                waited += 1
                if waited >= 2 && waited <= 12 {
                    write("\nHANG \(waited * 4) s, \(Date())\n")
                    write(work(of: mainPort))
                    if waited == 4 || waited == 12 { allThreads() } else { pthread_kill(main, SIGUSR2) }
                }
            }
        }
    }

    /// Is the main thread computing, or waiting for the disk? Its processor time and the pages read from disk so far.
    private static func work(of thread: thread_act_t) -> String {
        var states = [0, 0, 0, 0, 0, 0]
        for _ in 0..<100 {
            var info = thread_basic_info()
            var size = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
            let got = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &size)
                }
            }
            if got == KERN_SUCCESS { states[min(max(Int(info.run_state), 0), 5)] += 1 }
            usleep(2_000)
        }
        var info = thread_basic_info()
        var size = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &size)
            }
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let user = Double(info.user_time.seconds) + Double(info.user_time.microseconds) / 1_000_000
        let system = Double(info.system_time.seconds) + Double(info.system_time.microseconds) / 1_000_000
        return "WORK running \(states[1]) waiting \(states[3]) disk \(states[4]) of 100, "
            + "cpu user \(user) system \(system), pages from disk \(usage.ru_majflt)\n"
    }

    /// Every thread of the app: the main thread may be waiting for something another one holds.
    private static func allThreads() {
        #if arch(x86_64)
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return }
        let me = mach_thread_self()
        for n in 0..<Int(count) where list[n] != me {
            var state = x86_thread_state64_t()
            var size = mach_msg_type_number_t(MemoryLayout<x86_thread_state64_t>.size / MemoryLayout<UInt32>.size)
            var frames: [UInt64] = []
            frames.reserveCapacity(64)
            // Between stop and go nothing may be allocated: the stopped thread could hold the lock for that.
            thread_suspend(list[n])
            let got = withUnsafeMutablePointer(to: &state) { pointer in
                pointer.withMemoryRebound(to: natural_t.self, capacity: Int(size)) {
                    thread_get_state(list[n], thread_state_flavor_t(x86_THREAD_STATE64), $0, &size)
                }
            }
            if got == KERN_SUCCESS {
                frames.append(state.__rip)
                var next = state.__rbp
                var pair: (UInt64, UInt64) = (0, 0)
                while frames.count < 60 && next != 0 {
                    var read: vm_size_t = 0
                    let ok = withUnsafeMutablePointer(to: &pair) {
                        vm_read_overwrite(mach_task_self_, vm_address_t(next), 16, vm_address_t(UInt(bitPattern: $0)), &read)
                    }
                    guard ok == KERN_SUCCESS, pair.1 != 0 else { break }
                    frames.append(pair.1)
                    guard pair.0 > next else { break }
                    next = pair.0
                }
            }
            thread_resume(list[n])
            write("THREAD \(n)\n")
            for address in frames {
                var info = Dl_info()
                if dladdr(UnsafeRawPointer(bitPattern: UInt(address)), &info) != 0, let name = info.dli_sname {
                    let image = info.dli_fname.map { String(cString: $0).split(separator: "/").last.map(String.init) ?? "" } ?? ""
                    write("  \(image)  \(String(cString: name).prefix(150))\n")
                } else {
                    write("  0x\(String(address, radix: 16))\n")
                }
            }
        }
        #endif
    }

    private static func write(_ text: String) { _ = text.withCString { Darwin.write(file, $0, strlen($0)) } }
    private static func set(_ value: Bool) { lock.lock(); answered = value; lock.unlock() }
    private static func get() -> Bool { lock.lock(); defer { lock.unlock() }; return answered }
}
#endif
