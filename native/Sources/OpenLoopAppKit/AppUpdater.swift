import Observation
import Sparkle
import SwiftUI

/// Sparkle's standard updater: the App menu checks on demand and
/// Settings mirrors the automatic-check preference. Debug builds never start
/// it, so a development build is never replaced by a release.
@MainActor
@Observable
public final class AppUpdater {
  public private(set) var canCheckForUpdates = false
  public var automaticallyChecksForUpdates: Bool {
    didSet { controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates }
  }
  @ObservationIgnored private let controller: SPUStandardUpdaterController
  /// Sparkle reports session changes by KVO only; the mirror above keeps
  /// SwiftUI's observation of the menu item and its label.
  @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?

  public init() {
    #if DEBUG
      let starting = false
    #else
      let starting = true
    #endif
    controller = SPUStandardUpdaterController(
      startingUpdater: starting, updaterDelegate: nil, userDriverDelegate: nil)
    automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
    canCheckObservation = controller.updater.observe(
      \.canCheckForUpdates, options: [.initial, .new]
    ) { [weak self] updater, _ in
      MainActor.assumeIsolated { self?.canCheckForUpdates = updater.canCheckForUpdates }
    }
  }

  public func checkForUpdates() {
    controller.checkForUpdates(nil)
  }
}
