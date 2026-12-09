import Foundation

/// Locks the screen, the same as Control-Command-Q.
public enum ScreenLock {
    private typealias LockFunction = @convention(c) () -> Int32

    /// False when the private lock function is gone and `lock()` falls back to sleeping the display.
    public static var locksDirectly: Bool { lockFunction() != nil }

    public static func lock() {
        if let lockScreen = lockFunction() {
            _ = lockScreen()
            return
        }
        // Sleeping the display locks the Mac when it asks for the password right after sleep.
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        try? process.run()
    }

    /// There's no public API for locking. `SACLockScreenImmediate` is what the Lock Screen menu item calls.
    private static func lockFunction() -> LockFunction? {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else { return nil }
        return unsafeBitCast(symbol, to: LockFunction.self)
    }
}
