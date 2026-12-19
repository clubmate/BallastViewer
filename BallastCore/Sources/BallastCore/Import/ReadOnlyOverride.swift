import Foundation

/// Files and folders copied off a CD/DVD keep the medium's read-only mode
/// (`r--r--r--` files inside `r-xr-xr-x` folders): nothing in such a folder
/// can be replaced, moved out or created, although the user owns it all.
/// That mode is an artefact of the medium, not a decision — so an operation
/// that fails on it is retried once with the owner-write bit set, and the
/// original modes are restored afterwards.
///
/// Deliberate locks stay locks: an item with the Finder "Locked" (immutable)
/// flag is never touched, and items the user does not own cannot be changed
/// (the `chmod` fails) — in both cases the original error is rethrown.
public enum ReadOnlyOverride {
    public static func retrying<T>(lifting urls: [URL], _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch {
            let fm = FileManager.default
            var lifted: [(path: String, mode: Int)] = []
            defer {
                for item in lifted.reversed() {
                    try? fm.setAttributes([.posixPermissions: item.mode], ofItemAtPath: item.path)
                }
            }
            for url in urls {
                guard let attributes = try? fm.attributesOfItem(atPath: url.path),
                      let mode = (attributes[.posixPermissions] as? NSNumber)?.intValue,
                      mode & 0o200 == 0,
                      attributes[.immutable] as? Bool != true,
                      (try? fm.setAttributes(
                        [.posixPermissions: mode | 0o200], ofItemAtPath: url.path
                      )) != nil
                else { continue }
                lifted.append((url.path, mode))
            }
            guard !lifted.isEmpty else { throw error }
            return try body()
        }
    }
}
