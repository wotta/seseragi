import Foundation

/// Makes sure only one SoundFocus process uses a store at a time. The bundled app and a
/// `swift run` build share the same data folder, and two copies would overwrite each other's library.
public enum InstanceLock {
    /// Takes an exclusive lock on `url` for the rest of the process's life.
    /// Returns false when another process already holds it.
    public static func acquire(at url: URL) -> Bool {
        let descriptor = open(url.path(percentEncoded: false), O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { return true } // Can't lock at all: don't block the launch over it.
        if flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            close(descriptor)
            return false
        }
        // Deliberately left open: the OS releases the lock when the process exits.
        return true
    }
}
