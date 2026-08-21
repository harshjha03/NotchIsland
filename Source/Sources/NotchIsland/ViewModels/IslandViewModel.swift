import SwiftUI

/// Single source of UI truth; composes the independent services.
@MainActor
final class IslandViewModel: ObservableObject {
    @Published var isExpanded = false

    let media = MediaService()
    let battery = BatteryService()
    let stats = StatsService()
    let tray = FileTrayService()
    let camera = CameraService()
    let devices = DevicesService()
    let volumeHUD = VolumeHUDService()
    let clipboard = ClipboardService()
    let weather = WeatherService()
    let updates = UpdateService()
}
