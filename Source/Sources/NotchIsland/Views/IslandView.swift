import SwiftUI

/// The black island shape, top-anchored inside the (larger, transparent)
/// panel. Springs between collapsed and expanded sizes on hover; widget
/// content fades in when open. While media plays, the collapsed island
/// widens into a live pill (mini artwork + equalizer) flanking the notch.
struct IslandView: View {
    @ObservedObject var viewModel: IslandViewModel
    @ObservedObject var media: MediaService
    @ObservedObject var volumeHUD: VolumeHUDService
    @ObservedObject var calls: CallDetectionService
    @ObservedObject var headsetGuard: HeadsetGuardService
    var collapsedSize: CGSize
    var expandedSize: CGSize
    var collapsedRadius: CGFloat

    private static let expandedRadius: CGFloat = 24
    private static let pillExtra: CGFloat = 64
    private static let hudExtra: CGFloat = 130
    private static let spring = Animation.spring(response: 0.38, dampingFraction: 0.62)

    var body: some View {
        let expanded = viewModel.isExpanded
        let hud = expanded ? nil : volumeHUD.hud
        let notice = expanded || hud != nil ? nil : headsetGuard.notice
        let call = expanded || hud != nil || notice != nil ? nil : calls.activeCall
        let showPill = !expanded && hud == nil && notice == nil && call == nil
            && media.pill != nil
        let radius = expanded ? Self.expandedRadius : collapsedRadius
        let collapsedExtra: CGFloat = hud != nil || notice != nil
            ? Self.hudExtra
            : (call != nil || showPill ? Self.pillExtra : 0)
        let width = expanded ? expandedSize.width : collapsedSize.width + collapsedExtra
        let height = expanded ? expandedSize.height : collapsedSize.height
        let shape = UnevenRoundedRectangle(
            bottomLeadingRadius: radius,
            bottomTrailingRadius: radius,
            style: .continuous
        )

        ZStack(alignment: .top) {
            Color.clear
            shape
                .fill(.black)
                .frame(width: width, height: height)
                .overlay(alignment: .top) {
                    if expanded {
                        ExpandedView(
                            viewModel: viewModel,
                            notchHeight: collapsedSize.height,
                            notchWidth: collapsedSize.width
                        )
                            .transition(.opacity)
                    } else if let hud {
                        VolumeHUDView(hud: hud)
                            .frame(width: width, height: height)
                            .transition(.opacity)
                    } else if let notice {
                        HeadsetNoticeView(text: notice)
                            .frame(width: width, height: height)
                            .transition(.opacity)
                    } else if let call {
                        CallPill(call: call)
                            .frame(width: width, height: height)
                            .transition(.opacity)
                    } else if showPill {
                        LivePill(media: media)
                            .frame(width: width, height: height)
                            .transition(.opacity)
                    }
                }
                .clipShape(shape)
        }
        .animation(Self.spring, value: expanded)
        .animation(Self.spring, value: showPill)
        .animation(Self.spring, value: hud != nil)
        .animation(Self.spring, value: notice != nil)
        .animation(Self.spring, value: call != nil)
        .ignoresSafeArea()
    }
}

/// Active-call indicator: app icon on the left wing, live mic dot and
/// elapsed time on the right.
private struct CallPill: View {
    var call: CallDetectionService.Call

    var body: some View {
        HStack {
            AppIconImage(bundleID: call.bundleID, fallbackSymbol: "phone.fill")
                .frame(width: 18, height: 18)
            Spacer()
            HStack(spacing: 3) {
                Image(systemName: call.hasVideo ? "video.fill" : "mic.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.green)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(TimeFormat.mmss(context.date.timeIntervalSince(call.started)))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .padding(.horizontal, 7)
    }
}

/// Headphones on the left wing, what changed on the right wing.
private struct HeadsetNoticeView: View {
    var text: String

    var body: some View {
        HStack {
            Image(systemName: "headphones")
                .font(.system(size: 11))
                .foregroundStyle(.green)
                .frame(width: 18)
            Spacer()
            Text(text)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
    }
}

/// Speaker icon on the left wing, level bar on the right wing.
private struct VolumeHUDView: View {
    var hud: VolumeHUDService.HUD

    var body: some View {
        HStack {
            Image(systemName: hud.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 18)
            Spacer()
            Capsule()
                .fill(.white.opacity(0.25))
                .frame(width: 52, height: 4)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(.white)
                        .frame(width: 52 * CGFloat(hud.muted ? 0 : hud.level))
                }
        }
        .padding(.horizontal, 8)
    }
}

/// Mini artwork on the left wing, equalizer bars on the right wing; the
/// physical notch sits between them.
private struct LivePill: View {
    @ObservedObject var media: MediaService

    var body: some View {
        HStack {
            Group {
                if let artwork = media.pill?.artwork {
                    Image(nsImage: artwork).resizable().scaledToFill()
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(width: 18, height: 18)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            Spacer()
            EqualizerBars()
        }
        .padding(.horizontal, 7)
    }
}

private struct EqualizerBars: View {
    @State private var animating = false

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<3, id: \.self) { i in
                Capsule()
                    .fill(.white.opacity(0.9))
                    .frame(width: 2.5, height: animating ? 13 : 4)
                    .animation(
                        .easeInOut(duration: 0.45)
                            .repeatForever(autoreverses: true)
                            .delay(Double(i) * 0.13),
                        value: animating
                    )
            }
        }
        .frame(height: 14, alignment: .center)
        .onAppear { animating = true }
    }
}
