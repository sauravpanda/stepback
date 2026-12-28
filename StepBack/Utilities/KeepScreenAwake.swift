import SwiftUI
import UIKit

/// Disables the system idle timer while the modified view is on screen.
///
/// Apply to any practice surface (PracticeView, TrimView) so a
/// phone parked on a studio stand doesn't sleep mid-loop. Each view holds
/// the screen on for itself, and it may sleep again once none does. Views
/// swap in no fixed order when a tab changes, so one leaving must not
/// switch it off for the one arriving.
struct KeepScreenAwakeModifier: ViewModifier {
    /// Whether the view needs the screen on right now.
    let isActive: Bool

    @State private var holder = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { ScreenAwake.set(isActive, for: holder) }
            .onChange(of: isActive) { _, active in ScreenAwake.set(active, for: holder) }
            .onDisappear { ScreenAwake.set(false, for: holder) }
    }
}

/// Everyone currently keeping the screen on.
@MainActor
enum ScreenAwake {
    private static var holders: Set<UUID> = []

    static func set(_ isHeld: Bool, for holder: UUID) {
        if isHeld {
            holders.insert(holder)
        } else {
            holders.remove(holder)
        }
        UIApplication.shared.isIdleTimerDisabled = !holders.isEmpty
    }
}

extension View {
    func keepScreenAwake(while isActive: Bool = true) -> some View {
        modifier(KeepScreenAwakeModifier(isActive: isActive))
    }
}
