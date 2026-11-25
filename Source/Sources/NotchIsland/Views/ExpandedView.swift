import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Widget keys shared by the expanded layout and the settings window.
enum WidgetKey {
    static let media = "widget.media"
    static let battery = "widget.battery"
    static let stats = "widget.stats"
    static let tray = "widget.tray"
    static let mirror = "widget.mirror"
    static let devices = "widget.devices"
    static let volumeHUD = "widget.volumeHUD"
    static let clipboard = "widget.clipboard"
    static let weather = "widget.weather"
    static let pip = "widget.pip"
    static let calls = "widget.calls"
    static let headsetGuard = "widget.headsetGuard"
    // Appearance
    static let dwell = "appearance.dwell"
    static let fahrenheit = "appearance.fahrenheit"
}

/// Content of the open island, NotchNook-style: tab pills and gear in the
/// top strip flanking the physical notch, card-based body below it.
struct ExpandedView: View {
    @ObservedObject var viewModel: IslandViewModel
    var notchHeight: CGFloat
    var notchWidth: CGFloat

    @AppStorage(WidgetKey.battery) private var showBattery = true
    @AppStorage(WidgetKey.stats) private var showStats = true
    @AppStorage(WidgetKey.mirror) private var showMirror = true
    @AppStorage(WidgetKey.devices) private var showDevices = true
    @AppStorage(WidgetKey.clipboard) private var showClipboard = false
    @AppStorage(WidgetKey.weather) private var showWeather = false
    @AppStorage(WidgetKey.pip) private var showPiP = true

    private enum Tab { case island, tray, clips, pip }
    @State private var tab: Tab = .island
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                // Left wing: tabs.
                HStack(spacing: 6) {
                    TabPill(title: "Island", systemImage: "sparkles", selected: tab == .island) { tab = .island }
                    TabPill(title: "Tray", systemImage: "tray.fill", selected: tab == .tray) { tab = .tray }
                    if showClipboard {
                        TabPill(title: "Clips", systemImage: "doc.on.clipboard", selected: tab == .clips) { tab = .clips }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                // The physical notch sits here.
                Color.clear.frame(width: notchWidth)
                // Right wing: the PiP/call tab pill hugs the notch (left-
                // aligned), weather next, gear at the edge.
                HStack(spacing: 6) {
                    if showPiP {
                        TabPill(title: "PiP", systemImage: "video.fill", selected: tab == .pip) { tab = .pip }
                    }
                    if showWeather {
                        WeatherChip(weather: viewModel.weather)
                    }
                    Spacer(minLength: 0)
                    Button {
                        (NSApp.delegate as? AppDelegate)?.openSettings()
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(height: max(notchHeight - 8, 20))
            .padding(.horizontal, 14)
            .padding(.top, 4)

            Group {
                switch tab {
                case .island:
                    HStack(spacing: 10) {
                        Card {
                            LeftCardContent(
                                viewModel: viewModel,
                                showBattery: showBattery,
                                showStats: showStats
                            )
                        }
                        Card {
                            if showDevices {
                                DevicesWidget(devices: viewModel.devices)
                            } else {
                                Text("Devices disabled").font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 170)
                        if showMirror {
                            MirrorWidget(camera: viewModel.camera)
                        }
                    }
                case .tray:
                    Card {
                        TrayWidget(tray: viewModel.tray)
                    }
                case .clips:
                    Card {
                        ClipsWidget(clipboard: viewModel.clipboard)
                    }
                case .pip:
                    Card {
                        PiPTabWidget(viewModel: viewModel)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .onAppear { if showWeather { viewModel.weather.refreshIfStale() } }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Whole-island drop target: dragging a file anywhere over the open
        // island jumps to the Tray tab (front-and-center drop zone) and
        // captures the file. Fires reliably once the panel is interactive —
        // unlike guessing the drag from a passive global monitor.
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in viewModel.tray.add(url) }
                }
            }
            return true
        }
        .onChange(of: dropTargeted) { _, targeted in
            if targeted { tab = .tray }
        }
        // Disabling a feature must retire its tab too, or its content keeps
        // rendering (and polling) with no pill to represent it.
        .onChange(of: showPiP) { _, on in
            if !on, tab == .pip { tab = .island }
        }
        .onChange(of: showClipboard) { _, on in
            if !on, tab == .clips { tab = .island }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

/// The PiP tab: mirrored window plus all its controls (pick, stop, pin).
private struct PiPTabWidget: View {
    // Observed: pin state lives on the view model (a plain `var` here left
    // the Pin button label frozen).
    @ObservedObject var viewModel: IslandViewModel
    @ObservedObject private var pip: PiPService
    @ObservedObject private var calls: CallDetectionService

    init(viewModel: IslandViewModel) {
        self.viewModel = viewModel
        self.pip = viewModel.pip
        self.calls = viewModel.calls
    }

    var body: some View {
        HStack(spacing: 12) {
            if !pip.isActive, let call = calls.activeCall {
                // Active call, nothing mirrored yet (audio calls never
                // auto-mirror — there's no video to show).
                VStack(spacing: 5) {
                    AppIconImage(bundleID: call.bundleID, fallbackSymbol: "phone.fill")
                        .frame(width: 34, height: 34)
                    HStack(spacing: 4) {
                        Image(systemName: call.hasVideo ? "video.fill" : "mic.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.green)
                        Text("\(call.appName) call")
                            .font(.system(size: 11, weight: .semibold))
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(TimeFormat.mmss(context.date.timeIntervalSince(call.started)))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button("Mirror call window") { pip.mirrorApp(bundleID: call.bundleID, userInitiated: true) }
                        .font(.system(size: 10, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
            } else if pip.isActive {
                PiPLayerView(layer: pip.layer)
                    .aspectRatio(pip.aspect, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if pip.accessDenied {
                VStack(spacing: 6) {
                    Image(systemName: "lock.shield").font(.system(size: 18))
                    Text("Mirroring windows needs Screen Recording access.")
                        .font(.system(size: 10))
                        .multilineTextAlignment(.center)
                    Button("Open Screen Recording settings") {
                        NSWorkspace.shared.open(URL(
                            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
                    }
                    .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: "pip.enter").font(.system(size: 20))
                    Text("Mirror any window here —\nvideo calls, players, anything.")
                        .font(.system(size: 10))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: 6) {
                Menu {
                    if pip.choices.isEmpty {
                        Text(pip.accessDenied ? "No access" : "No call or video window")
                    }
                    ForEach(pip.choices) { choice in
                        Button(choice.label) { pip.select(choice.id) }
                    }
                } label: {
                    controlLabel(
                        icon: pip.isActive ? "arrow.triangle.2.circlepath" : "macwindow.badge.plus",
                        label: pip.isActive ? "Change" : "Pick",
                        tint: .white
                    )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                ControlButton(
                    icon: viewModel.isPinned ? "pin.fill" : "pin",
                    label: viewModel.isPinned ? "Pinned" : "Pin",
                    tint: viewModel.isPinned ? .yellow : .white
                ) { viewModel.isPinned.toggle() }
                if pip.isActive {
                    ControlButton(icon: "xmark", label: "Stop", tint: .red) { pip.stop(userInitiated: true) }
                }
                Spacer(minLength: 0)
            }
            .frame(width: 62)
        }
        // Keep the switcher list fresh while the tab is visible (calls end,
        // PiP windows close). First refresh triggers the one-time Screen
        // Recording prompt. The task cancels itself when the tab disappears.
        .task {
            while !Task.isCancelled {
                pip.refreshWindows(prompting: true)
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func controlLabel(icon: String, label: String, tint: Color) -> some View {
        ControlTile(icon: icon, label: label, tint: tint)
    }

    private struct ControlButton: View {
        var icon: String
        var label: String
        var tint: Color
        var action: () -> Void

        var body: some View {
            Button(action: action) {
                ControlTile(icon: icon, label: label, tint: tint)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct PiPLayerView: NSViewRepresentable {
    let layer: CALayer

    final class HostView: NSView {
        let hosted: CALayer

        init(hosted: CALayer) {
            self.hosted = hosted
            super.init(frame: .zero)
            wantsLayer = true
            layer?.addSublayer(hosted)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            hosted.frame = bounds
        }
    }

    func makeNSView(context: Context) -> HostView { HostView(hosted: layer) }
    func updateNSView(_ nsView: HostView, context: Context) {}
}

/// Temperature chip in the top strip (next to the gear).
private struct WeatherChip: View {
    @ObservedObject var weather: WeatherService
    @AppStorage(WidgetKey.fahrenheit) private var fahrenheit = false

    var body: some View {
        if let temp = weather.tempC {
            HStack(spacing: 4) {
                Image(systemName: weather.symbol)
                Text("\(Int((fahrenheit ? temp * 9 / 5 + 32 : temp).rounded()))°")
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color(white: 0.14)))
            .contentShape(Capsule())
            .onTapGesture {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.weather") {
                    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                }
            }
            .help("Open Weather")
        } else if weather.denied {
            Image(systemName: "location.slash")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .help("Weather needs location access")
        }
    }
}

private struct TabPill: View {
    var title: String
    var systemImage: String
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            // Unselected pills collapse to icon-only so four tabs fit the
            // wing beside the notch.
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                if selected { Text(title) }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(selected ? .white : .secondary)
            .padding(.horizontal, selected ? 12 : 8)
            .padding(.vertical, 5)
                .background(
                    Capsule().fill(selected ? Color(white: 0.16) : .clear)
                )
                .overlay(
                    Capsule().strokeBorder(Color.white.opacity(selected ? 0.25 : 0), lineWidth: 1)
                )
                // Unselected pills have a clear background, which SwiftUI
                // excludes from hit testing — make the whole capsule tappable.
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// NotchNook-style dark card surface.
private struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.07)))
    }
}

/// Media when something's playing, battery/stats otherwise. Its own view so
/// it observes MediaService directly (nested ObservableObjects don't
/// republish through the view model).
private struct LeftCardContent: View {
    var viewModel: IslandViewModel
    var showBattery: Bool
    var showStats: Bool
    @ObservedObject private var media: MediaService

    init(viewModel: IslandViewModel, showBattery: Bool, showStats: Bool) {
        self.viewModel = viewModel
        self.showBattery = showBattery
        self.showStats = showStats
        self.media = viewModel.media
    }

    var body: some View {
        if media.nowPlaying != nil {
            MediaWidget(media: media)
        } else {
            VStack(alignment: .leading, spacing: 5) {
                if showBattery { BatteryWidget(battery: viewModel.battery) }
                if showStats { StatsWidget(stats: viewModel.stats) }
                if !showBattery && !showStats {
                    Text("Enable widgets\nin settings")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

private struct MediaWidget: View {
    @ObservedObject var media: MediaService

    var body: some View {
        if let np = media.nowPlaying {
            HStack(spacing: 10) {
                if media.available.count > 1 {
                    // Vertical player switcher: click a dot (or two-finger
                    // swipe up/down) to control the other app.
                    VStack(spacing: 5) {
                        ForEach(media.available, id: \.bundleID) { info in
                            Circle()
                                .fill(info.bundleID == np.bundleID ? .white : Color(white: 0.35))
                                .frame(width: 5, height: 5)
                                .contentShape(Circle().inset(by: -4))
                                .onTapGesture { media.select(bundleID: info.bundleID) }
                        }
                    }
                }
                Group {
                    if let artwork = np.artwork {
                        Image(nsImage: artwork).resizable().scaledToFill()
                    } else {
                        Image(systemName: "music.note")
                            .font(.system(size: 22))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(white: 0.14))
                    }
                }
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
                .onTapGesture { media.openPlayer() }
                .help("Open player")
                .overlay(alignment: .bottomTrailing) {
                    AppIconImage(bundleID: np.bundleID)
                        .frame(width: 24, height: 24)
                        .offset(x: 6, y: 6)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(np.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(2)
                    Text(np.artist)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(spacing: 16) {
                        Button { media.previous() } label: { Image(systemName: "backward.fill") }
                        Button { media.playPause() } label: {
                            Image(systemName: np.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 14))
                        }
                        Button { media.next() } label: { Image(systemName: "forward.fill") }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .padding(.top, 2)
                    ProgressView(value: min(np.position, np.duration), total: max(np.duration, 1))
                        .progressViewStyle(.linear)
                        .tint(.white)
                        .scaleEffect(y: 0.6)
                    HStack {
                        Text(TimeFormat.mmss(np.position))
                        Spacer()
                        Text(TimeFormat.mmss(np.duration))
                    }
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // Swipe gestures only arm while the cursor is over this card.
            .onHover { media.swipeArmed = $0 }
            .onDisappear { media.swipeArmed = false }
        }
    }

    private static func time(_ s: Double) -> String {
        let t = Int(s.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

private struct BatteryWidget: View {
    @ObservedObject var battery: BatteryService

    var body: some View {
        if battery.hasBattery {
            HStack(spacing: 4) {
                Image(systemName: battery.isCharging ? "battery.100percent.bolt" : symbol)
                Text("\(battery.percent)%")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
        }
    }

    private var symbol: String {
        switch battery.percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

private struct StatsWidget: View {
    @ObservedObject var stats: StatsService

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(String(format: "CPU %.0f%%", stats.cpuPercent))
            Text(String(format: "RAM %.1f/%.0f GB", stats.memUsedGB, stats.memTotalGB))
            Text("↓ \(Self.rate(stats.netDownBps))  ↑ \(Self.rate(stats.netUpBps))")
        }
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .foregroundStyle(.secondary)
        .onAppear { stats.start() }
        .onDisappear { stats.stop() }
    }

    private static func rate(_ bps: Double) -> String {
        switch bps {
        case ..<1024: String(format: "%.0f B/s", bps)
        case ..<1_048_576: String(format: "%.0f KB/s", bps / 1024)
        default: String(format: "%.1f MB/s", bps / 1_048_576)
        }
    }
}

private struct TrayWidget: View {
    @ObservedObject var tray: FileTrayService
    @State private var targeted = false

    var body: some View {
        Group {
            if tray.files.isEmpty {
                VStack(spacing: 3) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 16))
                    Text("Drop files here — tap to AirDrop, drag out to copy")
                        .font(.system(size: 10))
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 6) {
                    HStack(spacing: 10) {
                        ForEach(tray.files.suffix(6), id: \.self) { url in
                            VStack(spacing: 1) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                    .resizable()
                                    .frame(width: 30, height: 30)
                                Text(url.lastPathComponent)
                                    .font(.system(size: 8))
                                    .lineLimit(1)
                                    .frame(maxWidth: 48)
                            }
                            // Tap = AirDrop; drag out = copy to Finder / any
                            // app (drop wherever you want the file).
                            .onTapGesture { tray.airDrop([url]) }
                            .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
                            .help("Tap to AirDrop · drag out to copy elsewhere")
                        }
                    }
                    HStack(spacing: 12) {
                        Button("AirDrop all") { tray.airDrop(tray.files) }
                        Button("Clear") { tray.files.removeAll() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    targeted ? Color.white : Color.white.opacity(0.15),
                    style: StrokeStyle(lineWidth: 1, dash: [5])
                )
        )
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in tray.add(url) }
                }
            }
            return true
        }
    }
}

/// Windows-style (Win+V) clipboard history: full text of each clip, click
/// anywhere on a card to put it back on the clipboard for pasting.
private struct ClipsWidget: View {
    @ObservedObject var clipboard: ClipboardService
    @State private var copiedID: ClipboardService.Clip.ID?

    var body: some View {
        if clipboard.clips.isEmpty {
            VStack(spacing: 3) {
                Image(systemName: "doc.on.clipboard").font(.system(size: 16))
                Text("Copy something — text lands here.\nConcealed items (passwords) are never captured.")
                    .font(.system(size: 9))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(clipboard.clips) { clip in
                        HStack(alignment: .top, spacing: 6) {
                            // No .textSelection here — it swallows the tap;
                            // the whole card must copy on click.
                            switch clip.content {
                            case .text(let text):
                                Text(text)
                                    .font(.system(size: 10))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            case .image(let thumbnail, _, _):
                                Image(nsImage: thumbnail)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 80)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                            Image(systemName: copiedID == clip.id ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9))
                                .foregroundStyle(copiedID == clip.id ? .green : .secondary)
                        }
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.13)))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            clipboard.copyBack(clip)
                            copiedID = clip.id
                        }
                        .help("Click to copy")
                    }
                }
            }
        }
    }
}

/// The Mirror circle: idle icon → click → camera prompt (first time) →
/// live mirrored preview inside the circle. Click again to stop; leaving
/// the island open/closed doesn't matter — stop tears the session down.
private struct MirrorWidget: View {
    @ObservedObject var camera: CameraService

    var body: some View {
        ZStack {
            if camera.isRunning {
                CameraPreview(session: camera.session)
            } else {
                VStack(spacing: 5) {
                    Image(systemName: camera.denied ? "video.slash" : "web.camera")
                        .font(.system(size: 26))
                    Text(camera.denied ? "No access" : "Mirror")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(.secondary)
            }
        }
        .frame(width: 112, height: 112)
        .background(Circle().fill(Color(white: 0.07)))
        .clipShape(Circle())
        .contentShape(Circle())
        .onTapGesture { camera.toggle() }
        .onDisappear { camera.stop() }
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    final class PreviewNSView: NSView {
        let previewLayer: AVCaptureVideoPreviewLayer

        init(session: AVCaptureSession) {
            previewLayer = AVCaptureVideoPreviewLayer(session: session)
            super.init(frame: .zero)
            wantsLayer = true
            previewLayer.videoGravity = .resizeAspectFill
            if let connection = previewLayer.connection, connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
            layer?.addSublayer(previewLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            previewLayer.frame = bounds
        }
    }

    func makeNSView(context: Context) -> PreviewNSView { PreviewNSView(session: session) }
    func updateNSView(_ nsView: PreviewNSView, context: Context) {}
}

/// Control-center-style device list: audio outputs (click to route sound
/// there) plus other connected Bluetooth devices, with battery where the
/// device reports one.
private struct DevicesWidget: View {
    @ObservedObject var devices: DevicesService

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 3) {
                sectionLabel("SPEAKER")
                ForEach(devices.outputs) { output in
                    row(output, icon: Self.icon(for: output)) { devices.selectOutput(output) }
                }
                sectionLabel("MIC")
                ForEach(devices.inputs) { input in
                    row(input, icon: "mic.fill") { devices.selectInput(input) }
                }
                // Connected BT devices that aren't audio outputs (mouse, …).
                ForEach(devices.otherDevices) { device in
                    HStack(spacing: 5) {
                        Image(systemName: "wave.3.right")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                        Text(device.name)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if !device.battery.isEmpty {
                            Text(device.battery)
                                .font(.system(size: 8, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 5)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { devices.refresh() }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 5)
            .padding(.top, 2)
    }

    private func row(
        _ device: DevicesService.Output, icon: String, action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(device.name)
                .font(.system(size: 10, weight: device.isDefault ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 4)
            if let level = devices.battery[device.name] {
                Text(level)
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "checkmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.green)
                .opacity(device.isDefault ? 1 : 0)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 5)
        .background(
            RoundedRectangle(cornerRadius: 5)
                .fill(device.isDefault ? Color(white: 0.15) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .help("Use \(device.name)")
    }

    private static func icon(for output: DevicesService.Output) -> String {
        if output.isBluetooth { return "wave.3.right.circle.fill" }
        // Apple wired buds report as "EarPods", third-party as "External
        // Headphones", USB headsets by product name.
        let earwear = ["headphone", "earphone", "earpod", "headset", "buds"]
        if earwear.contains(where: output.name.localizedCaseInsensitiveContains) {
            return "headphones"
        }
        return "laptopcomputer"
    }
}



/// The one control-tile style (menu label and buttons must not drift).
struct ControlTile: View {
    var icon: String
    var label: String
    var tint: Color

    var body: some View {
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 13))
            Text(label).font(.system(size: 8, weight: .semibold))
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color(white: 0.14)))
    }
}

/// App icon by bundle id, resolved once and cached — the Launch Services
/// lookup was previously re-run on every body evaluation at three sites.
struct AppIconImage: View {
    let bundleID: String
    var fallbackSymbol = "app.fill"

    @MainActor private static var cache: [String: NSImage] = [:]

    var body: some View {
        if let icon = Self.icon(for: bundleID) {
            Image(nsImage: icon).resizable()
        } else {
            Image(systemName: fallbackSymbol).foregroundStyle(.secondary)
        }
    }

    @MainActor private static func icon(for bundleID: String) -> NSImage? {
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = icon
        return icon
    }
}

/// Shared elapsed/track-time formatter (was three drifting copies).
enum TimeFormat {
    static func mmss(_ seconds: Double) -> String {
        let t = max(0, Int(seconds.rounded()))
        if t >= 3600 {
            return String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
        }
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
