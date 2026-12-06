import SwiftUI
import UIKit

@main
struct IconComparisonApp: App {
    var body: some Scene {
        WindowGroup { IconComparisonView() }
    }
}

@MainActor
private struct IconComparisonView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var active = "Loading"
    @State private var result = "Idle"
    @State private var busy = false

    var body: some View {
        VStack(spacing: 24) {
            Text("Alternate Icon Comparison").font(.title2)
            Text(active).accessibilityIdentifier("activeIcon")
            Text(result).accessibilityIdentifier("requestResult")
            Text(UIApplication.shared.supportsAlternateIcons ? "Supported" : "Unsupported")
                .accessibilityIdentifier("iconAvailability")
            Button("Primary") { change(to: nil) }.accessibilityIdentifier("iconPrimary")
            Button("Alternate") { change(to: "ProbeAlternate") }.accessibilityIdentifier("iconAlternate")
        }
        .buttonStyle(.borderedProminent)
        .disabled(busy)
        .onAppear { readActiveIcon() }
        .onChange(of: scenePhase) { _, value in
            if value == .active { readActiveIcon() }
        }
    }

    private func readActiveIcon() {
        active = UIApplication.shared.alternateIconName ?? "Primary"
    }

    private func change(to name: String?) {
        guard !busy else { return }
        busy = true
        result = "Pending"
        UIApplication.shared.setAlternateIconName(name) { error in
            Task { @MainActor in
                readActiveIcon()
                if let error = error as NSError? {
                    result = "Failure: \(error.domain) (\(error.code))"
                } else {
                    result = "Success"
                }
                busy = false
            }
        }
    }
}
