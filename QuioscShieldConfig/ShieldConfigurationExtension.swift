import ManagedSettings
import ManagedSettingsUI
import UIKit

/// Overrides take `Application`, `WebDomain`, and `ActivityCategory` — not
/// tokens. A token signature without `override` compiles and is never called.
/// Every overload posts the handoff (without waiting) and returns at once:
/// the system shows its default shield if this takes too long.
final class ShieldConfigurationExtension: ShieldConfigurationDataSource {
    override func configuration(shielding application: Application) -> ShieldConfiguration {
        HandoffNotification.scheduleIfNeeded()
        return QuioscShield.copy
    }

    override func configuration(
        shielding application: Application,
        in category: ActivityCategory
    ) -> ShieldConfiguration {
        HandoffNotification.scheduleIfNeeded()
        return QuioscShield.copy
    }

    override func configuration(shielding webDomain: WebDomain) -> ShieldConfiguration {
        HandoffNotification.scheduleIfNeeded()
        return QuioscShield.copy
    }

    override func configuration(
        shielding webDomain: WebDomain,
        in category: ActivityCategory
    ) -> ShieldConfiguration {
        HandoffNotification.scheduleIfNeeded()
        return QuioscShield.copy
    }
}

enum QuioscShield {
    static var copy: ShieldConfiguration {
        // On iOS 26.5+ the primary button opens Quiosc; earlier it only closes,
        // so it must not be labeled as if it opens the app.
        let opensApp: Bool
        if #available(iOS 26.5, *) { opensApp = true } else { opensApp = false }

        let subtitle = opensApp
            ? "Today’s papers are ready."
            : "Today’s papers are ready. Tap the notification, or open Quiosc from the Home Screen."

        return ShieldConfiguration(
            backgroundBlurStyle: .systemThinMaterial,
            backgroundColor: UIColor(red: 0.98, green: 0.97, blue: 0.94, alpha: 1),
            icon: UIImage(systemName: "newspaper"),
            title: ShieldConfiguration.Label(text: "Time for the paper", color: UIColor(white: 0.08, alpha: 1)),
            subtitle: ShieldConfiguration.Label(text: subtitle, color: UIColor(white: 0.25, alpha: 1)),
            primaryButtonLabel: ShieldConfiguration.Label(text: opensApp ? "Read Quiosc" : "Close", color: .white),
            primaryButtonBackgroundColor: UIColor(white: 0.12, alpha: 1),
            secondaryButtonLabel: nil
        )
    }
}
