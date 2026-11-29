import AVFoundation
import AVKit
import SwiftUI

/// Apple's speaker picker: tap it to send the app's sound to an AirPlay 2 speaker (or back to the phone).
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = UIColor(Theme.ink)
        picker.activeTintColor = UIColor(Theme.crimson)
        picker.prioritizesVideoDevices = false
        picker.accessibilityIdentifier = "sounds.airplay"
        return picker
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

/// The speaker the app's sound goes to now, e.g. "Living Room" or "iPhone", kept up to date as it changes.
@MainActor
@Observable
final class AudioRouteWatcher {
    private(set) var speakerName = AudioRouteWatcher.currentName()
    private(set) var isAirPlay = AudioRouteWatcher.currentIsAirPlay()
    @ObservationIgnored private var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.speakerName = AudioRouteWatcher.currentName()
                self?.isAirPlay = AudioRouteWatcher.currentIsAirPlay()
            }
        }
    }

    nonisolated private static func currentName() -> String {
        AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "This phone"
    }

    nonisolated private static func currentIsAirPlay() -> Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
    }
}
