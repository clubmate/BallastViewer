import AppKit

/// Exists for exactly one job: draining pending write-through mutations before
/// the process exits. WAL protects against corruption on a hard kill, but a
/// rating pressed immediately before ⌘Q would otherwise race process exit and
/// silently lose its commit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Injected by BallastViewerApp at startup.
    static weak var controller: LibraryController?

    /// Injected by BallastViewerApp at startup: the Picker's queued moves and
    /// rotation writes are finished before the process exits, too.
    static weak var picker: PhotoPickerModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let controller = Self.controller.flatMap { $0.writePipeline != nil ? $0 : nil }
        let picker = Self.picker
        guard controller != nil || picker != nil else { return .terminateNow }
        Task { @MainActor in
            await picker?.drainFileOperations()
            await controller?.drainWrites()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
