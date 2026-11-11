import UIKit

/// Time iOS grants to finish work the user started (a reply, a script, a
/// summary) if they leave the app meanwhile, about 30 seconds. When it runs
/// out, iOS suspends the app and the work stops where it was.
@MainActor
final class BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        // The handler keeps this object alive until the time is given back,
        // even if whoever asked for it is gone.
        task = UIApplication.shared.beginBackgroundTask(withName: name) { [self] in
            MainActor.assumeIsolated { self.end() }
        }
    }

    /// Gives the time back. Safe to call more than once.
    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
