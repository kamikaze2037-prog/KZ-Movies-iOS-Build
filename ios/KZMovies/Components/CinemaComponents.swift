import SwiftUI
import UIKit

struct SectionHeader: View {
    let title: String
    var actionLabel: String?
    var onAction: (() -> Void)?

    @Environment(\.cinemaAccent) private var accent

    var body: some View {
        HStack(alignment: .center) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(accent.primary)
                    .frame(width: 3, height: 15)
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(CinemaPalette.pureFrost)
                    .lineLimit(1)
            }
            Spacer()
            if let actionLabel = actionLabel, let onAction = onAction {
                Button(action: onAction) {
                    HStack(spacing: 2) {
                        Text(actionLabel)
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundColor(accent.primary)
                }
            }
        }
        .padding(.horizontal, LayoutMetrics.edgePadding)
    }
}

/// Compact 2:3 poster card optimized for iPhone 7 (3 columns @ 375pt = ~111pt wide, zero blur).
struct MoviePosterCard: View {
    let movie: MovieItem
    var width: CGFloat = 108

    @Environment(\.cinemaAccent) private var accent

    private var pixelTarget: CGFloat {
        // 2x Retina scale on iPhone 7
        max(220, min(360, width * 2.2))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                CachedCinemaImage(
                    urlString: movie.bestPosterUrl,
                    maxPixelSize: pixelTarget,
                    contentMode: .fill
                )
                .frame(width: width, height: width / LayoutMetrics.posterAspect)
                .cornerRadius(10)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(CinemaPalette.cardBorder, lineWidth: 0.7)
                )

                // Top-left quality badge
                if !movie.quality.isEmpty {
                    Text(movie.quality.uppercased())
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.76))
                        .cornerRadius(4)
                        .padding(5)
                }

                // Bottom overlay badges (episode + rating)
                VStack {
                    Spacer()
                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.82)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 36)
                    .overlay(
                        HStack(spacing: 4) {
                            if !movie.episodeCurrent.isEmpty {
                                Text(shortEpisodeBadge(movie.episodeCurrent))
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundColor(CinemaPalette.pureFrost)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 2)
                            if movie.rating > 0 {
                                HStack(spacing: 1.5) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 7.5))
                                        .foregroundColor(CinemaPalette.champagneGold)
                                    Text(String(format: "%.1f", movie.rating))
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundColor(.white)
                                }
                            }
                        }
                        .padding(.horizontal, 5)
                        .padding(.bottom, 4),
                        alignment: .bottom
                    )
                    .cornerRadius(10)
                }
            }
            .frame(width: width, height: width / LayoutMetrics.posterAspect)

            Text(movie.name)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(CinemaPalette.pureFrost)
                .lineLimit(2)
                .frame(width: width, alignment: .leading)

            HStack(spacing: 4) {
                if movie.year > 0 {
                    Text(String(movie.year))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(CinemaPalette.mutedSlate)
                }
                if movie.year > 0 && !movie.lang.isEmpty {
                    Text("•")
                        .font(.system(size: 9))
                        .foregroundColor(CinemaPalette.mutedSlate)
                }
                if !movie.lang.isEmpty {
                    Text(shortLang(movie.lang))
                        .font(.system(size: 10))
                        .foregroundColor(CinemaPalette.softSilver.opacity(0.85))
                        .lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width, alignment: .topLeading)
    }

    private func shortEpisodeBadge(_ raw: String) -> String {
        raw.replacingOccurrences(of: "Hoàn Tất ", with: "Full ")
            .replacingOccurrences(of: "Hoàn tất ", with: "Full ")
    }

    private func shortLang(_ raw: String) -> String {
        if raw.lowercased().contains("lồng") { return "Lồng tiếng" }
        if raw.lowercased().contains("thuyết") { return "Thuyết minh" }
        return "Vietsub"
    }
}

struct RankedMovieCard: View {
    let rank: Int
    let movie: MovieItem
    var width: CGFloat = 104

    @Environment(\.cinemaAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .bottomLeading) {
                MoviePosterCard(movie: movie, width: width)
                    .overlay(
                        Text("\(rank)")
                            .font(.system(size: 32, weight: .black, design: .rounded))
                            .foregroundColor(rank <= 3 ? accent.primary : CinemaPalette.pureFrost)
                            .shadow(color: Color.black.opacity(0.9), radius: 2, x: 0, y: 1)
                            .padding(.leading, 4)
                            .padding(.bottom, 50),
                        alignment: .bottomLeading
                    )
            }
        }
    }
}

struct ContinueWatchingCard: View {
    let entry: WatchHistoryEntry
    var width: CGFloat = 196
    let onTap: () -> Void

    @Environment(\.cinemaAccent) private var accent

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottom) {
                    CachedCinemaImage(
                        urlString: entry.bestBackdropUrl,
                        maxPixelSize: 420,
                        contentMode: .fill
                    )
                    .frame(width: width, height: width * 9.0 / 16.0)

                    LinearGradient(
                        colors: [Color.clear, Color.black.opacity(0.85)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 32))
                        .foregroundColor(.white.opacity(0.92))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    VStack(spacing: 4) {
                        HStack {
                            Text(entry.episodeName)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.75))
                                .cornerRadius(4)
                            Spacer()
                            Text(Formatters.durationCompact(ms: entry.positionMs))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundColor(CinemaPalette.pureFrost)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.24))
                                Capsule().fill(accent.primary)
                                    .frame(width: geo.size.width * CGFloat(entry.progressFraction))
                            }
                        }
                        .frame(height: 3)
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 7)
                }
                .frame(width: width, height: width * 9.0 / 16.0)
                .cornerRadius(10)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(CinemaPalette.cardBorder, lineWidth: 0.7)
                )

                Text(entry.movieName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(CinemaPalette.pureFrost)
                    .lineLimit(1)
                    .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(PlainButtonStyle())
    }
}

struct EmptyCinemaState: View {
    let icon: String
    let title: String
    let subtitle: String
    var actionLabel: String?
    var onAction: (() -> Void)?

    @Environment(\.cinemaAccent) private var accent

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(CinemaPalette.elevated)
                    .frame(width: 64, height: 64)
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(accent.primary)
            }
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(CinemaPalette.pureFrost)
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundColor(CinemaPalette.mutedSlate)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            if let label = actionLabel, let action = onAction {
                Button(action: action) {
                    Text(label)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(accent.onPrimary)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(accent.primary)
                        .cornerRadius(12)
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }
}

/// Lightweight skeleton grid with gentle GPU opacity pulse (no heavy blur shaders on A10 Fusion).
struct PosterGridSkeleton: View {
    var count: Int = 9
    private var cardWidth: CGFloat { LayoutMetrics.threeColumnPosterWidth }
    @State private var isPulsing = false

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: LayoutMetrics.gridSpacing), count: 3),
            spacing: 12
        ) {
            ForEach(0..<count, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 5) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(CinemaPalette.elevated)
                        .frame(height: cardWidth / LayoutMetrics.posterAspect)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(CinemaPalette.elevated)
                        .frame(height: 11)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(CinemaPalette.elevated.opacity(0.65))
                        .frame(width: cardWidth * 0.6, height: 9)
                }
            }
        }
        .opacity(isPulsing ? 0.55 : 1.0)
        .padding(.horizontal, LayoutMetrics.edgePadding)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        }
    }
}

/// Crisp tactile press animation (scale + slight dim) tuned for 60fps on iPhone 7.
struct CinemaPressButtonStyle: ButtonStyle {
    var scaleAmount: CGFloat = 0.955

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scaleAmount : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

extension View {
    func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
