import SwiftUI

/// Open notch: one line while something is being downloaded.
struct DownloadProgressRow: View {
    @ObservedObject private var downloads = DownloadMonitor.shared

    var body: some View {
        if let item = downloads.items.first {
            Button { downloads.openFolder() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(nsColor: .systemBlue))
                    Text(downloads.items.count > 1 ? "\(item.name) 외 \(downloads.items.count - 1)개" : item.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 260, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let fraction = item.fraction {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.16))
                                Capsule().fill(Color(nsColor: .systemBlue))
                                    .frame(width: max(4, geo.size.width * fraction))
                                    .animation(.linear(duration: 0.8), value: fraction)
                            }
                        }
                        .frame(height: 4)
                    } else {
                        Spacer(minLength: 0)
                    }
                    Text(item.progressText)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                        .fixedSize()
                }
                .frame(height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(.notch)
            .notchHelp("누르면 다운로드 폴더를 열어요.")
            .accessibilityLabel("다운로드 중, \(item.name), \(item.progressText)")
            .transition(.opacity)
        }
    }
}

/// Closed notch, right of the camera.
struct DownloadClosedWing: View {
    let item: DownloadItem

    var body: some View {
        HStack(spacing: 5) {
            if let fraction = item.fraction {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.2), lineWidth: 2.2)
                    Circle().trim(from: 0, to: max(0.03, fraction))
                        .stroke(Color(nsColor: .systemBlue), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.8), value: fraction)
                }
                .frame(width: 12, height: 12)
            }
            Text(item.progressText)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, 5)
        .frame(maxHeight: .infinity, alignment: .center)
        .transition(.opacity.combined(with: .scale(scale: 0.6)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("다운로드 중 \(item.progressText)")
    }
}

/// Closed notch, left of the camera, when no cover is there.
struct DownloadClosedIcon: View {
    var body: some View {
        Image(systemName: "arrow.down.circle.fill")
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Color(nsColor: .systemBlue))
            .padding(.leading, 9)
            .padding(.trailing, 5)
            .frame(maxHeight: .infinity, alignment: .center)
            .transition(.opacity.combined(with: .scale(scale: 0.6)))
            .accessibilityHidden(true)
    }
}
