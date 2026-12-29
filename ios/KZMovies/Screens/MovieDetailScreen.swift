import SwiftUI

struct MovieDetailScreen: View {
    let slug: String

    @EnvironmentObject private var appState: AppState
    @Environment(\.cinemaAccent) private var accent
    @Environment(\.presentationMode) private var presentationMode

    @State private var uiState: MovieDetailUiState = .loading
    @State private var selectedServerIndex = 0
    @State private var expandSynopsis = false
    @State private var reverseEpisodes = false
    @State private var episodeQuery = ""
    @State private var didSyncHistoryServer = false
    @State private var favoriteBounce = false
    @FocusState private var isEpisodeSearchFocused: Bool

    private var history: WatchHistoryEntry? {
        appState.historyForMovie(slug: slug)
    }

    private var isFav: Bool {
        appState.isFavorite(slug: slug)
    }

    var body: some View {
        ZStack {
            CinemaPalette.black.ignoresSafeArea()

            switch uiState {
            case .loading:
                VStack(spacing: 14) {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: accent.primary))
                        .scaleEffect(1.2)
                    Text("Đang tải thông tin phim…")
                        .font(.system(size: 13))
                        .foregroundColor(CinemaPalette.mutedSlate)
                }
                .transition(.opacity)

            case .error(let message):
                EmptyCinemaState(
                    icon: "exclamationmark.triangle",
                    title: "Không thể tải thông tin phim",
                    subtitle: message,
                    actionLabel: "Thử lại",
                    onAction: { Task { await loadDetail() } }
                )
                .transition(.opacity)

            case .success(let movie, let similarMovies, let isLoadingSimilar):
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        heroSection(movie: movie)
                        actionButtons(movie: movie)
                            .padding(.horizontal, LayoutMetrics.edgePadding)

                        metadataSection(movie: movie)
                            .padding(.horizontal, LayoutMetrics.edgePadding)

                        if !movie.content.isEmpty {
                            synopsisSection(content: movie.content)
                                .padding(.horizontal, LayoutMetrics.edgePadding)
                        }

                        if !movie.servers.isEmpty {
                            episodesSection(movie: movie)
                                .padding(.horizontal, LayoutMetrics.edgePadding)
                        }

                        if isLoadingSimilar {
                            HStack {
                                Spacer()
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: accent.primary))
                                Spacer()
                            }
                            .padding(.vertical, 12)
                        } else if !similarMovies.isEmpty {
                            similarSection(movies: similarMovies)
                        }
                    }
                    .padding(.bottom, 28)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.easeOut(duration: 0.25), value: detailStateKey)
        .navigationBarHidden(false)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if case .success(let movie, _, _) = uiState {
                    Button {
                        appState.toggleFavorite(detail: movie)
                        triggerHeartBounce()
                    } label: {
                        Image(systemName: isFav ? "heart.fill" : "heart")
                            .foregroundColor(isFav ? accent.primary : CinemaPalette.pureFrost)
                            .scaleEffect(favoriteBounce ? 1.32 : 1.0)
                    }
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Ẩn bàn phím") {
                    isEpisodeSearchFocused = false
                    hideKeyboard()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(accent.primary)
            }
        }
        .task(id: slug) {
            await loadDetail()
        }
    }

    private var detailStateKey: Int {
        switch uiState {
        case .loading: return 0
        case .error: return 1
        case .success: return 2
        }
    }

    private func triggerHeartBounce() {
        withAnimation(.spring(response: 0.22, dampingFraction: 0.5)) {
            favoriteBounce = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                favoriteBounce = false
            }
        }
    }

    private func heroSection(movie: MovieDetail) -> some View {
        let width = UIScreen.main.bounds.width
        let heroH: CGFloat = min(210, width * 0.56)

        return ZStack(alignment: .bottomLeading) {
            CachedCinemaImage(
                urlString: movie.bestBackdropUrl,
                maxPixelSize: 750,
                contentMode: .fill
            )
            .frame(width: width, height: heroH)

            LinearGradient(
                colors: [Color.black.opacity(0.2), CinemaPalette.black],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(width: width, height: heroH)

            HStack(alignment: .bottom, spacing: 12) {
                CachedCinemaImage(
                    urlString: movie.bestPosterUrl,
                    maxPixelSize: 300,
                    contentMode: .fill
                )
                .frame(width: 88, height: 132)
                .cornerRadius(10)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(CinemaPalette.glassStroke, lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(movie.name)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(2)

                    if !movie.originName.isEmpty {
                        Text(movie.originName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(CinemaPalette.softSilver)
                            .lineLimit(1)
                    }

                    HStack(spacing: 5) {
                        badge(movie.quality.uppercased(), bg: accent.primary, fg: accent.onPrimary)
                        if !movie.lang.isEmpty {
                            badge(movie.lang, bg: CinemaPalette.elevated, fg: CinemaPalette.pureFrost)
                        }
                        if movie.rating > 0 {
                            badge(String(format: "★ %.1f", movie.rating), bg: CinemaPalette.elevated, fg: CinemaPalette.champagneGold)
                        }
                    }

                    HStack(spacing: 6) {
                        if movie.year > 0 {
                            Text("\(movie.year)")
                        }
                        if !movie.time.isEmpty {
                            Text("• \(movie.time)")
                        }
                        if !movie.episodeCurrent.isEmpty {
                            Text("• \(movie.episodeCurrent)")
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundColor(CinemaPalette.mutedSlate)
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, LayoutMetrics.edgePadding)
            .padding(.bottom, 6)
        }
    }

    private func badge(_ text: String, bg: Color, fg: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold))
            .foregroundColor(fg)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(bg)
            .cornerRadius(5)
    }

    private func actionButtons(movie: MovieDetail) -> some View {
        let currentEps = movie.servers.indices.contains(selectedServerIndex) ? movie.servers[selectedServerIndex].episodes : []
        let resumeIdx = findEpisodeIndex(in: currentEps, history: history) ?? 0
        let hasHistory = history != nil && (history?.positionMs ?? 0) >= 2000

        return HStack(spacing: 10) {
            Button {
                let resumeMs = (hasHistory && history?.episodeSlug == currentEps[safe: resumeIdx]?.slug) ? (history?.positionMs ?? 0) : 0
                appState.openPlayer(movie: movie, serverIndex: selectedServerIndex, episodeIndex: resumeIdx, resumePositionMs: resumeMs)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "play.fill")
                    Text(hasHistory ? "Xem tiếp \(history?.episodeName ?? "")" : "Xem ngay")
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                }
                .foregroundColor(accent.onPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(currentEps.isEmpty ? CinemaPalette.cardHigh : accent.primary)
                .cornerRadius(12)
            }
            .buttonStyle(CinemaPressButtonStyle())
            .disabled(currentEps.isEmpty)

            Button {
                appState.toggleFavorite(detail: movie)
                triggerHeartBounce()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isFav ? "heart.fill" : "heart")
                        .scaleEffect(favoriteBounce ? 1.3 : 1.0)
                    Text(isFav ? "Đã lưu" : "Lưu")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(isFav ? accent.primary : CinemaPalette.pureFrost)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(isFav ? accent.primaryContainer : CinemaPalette.elevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isFav ? accent.primary.opacity(0.5) : CinemaPalette.cardBorder, lineWidth: 1)
                )
                .cornerRadius(12)
            }
            .buttonStyle(CinemaPressButtonStyle())
        }
    }

    private func metadataSection(movie: MovieDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !movie.categories.isEmpty {
                metaRow(label: "Thể loại:", value: movie.categories.joined(separator: ", "))
            }
            if !movie.countries.isEmpty {
                metaRow(label: "Quốc gia:", value: movie.countries.joined(separator: ", "))
            }
            if !movie.directors.isEmpty {
                metaRow(label: "Đạo diễn:", value: movie.directors.joined(separator: ", "))
            }
            if !movie.actors.isEmpty {
                metaRow(label: "Diễn viên:", value: movie.actors.prefix(8).joined(separator: ", "))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CinemaPalette.surface)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(CinemaPalette.cardBorder, lineWidth: 0.7))
        .cornerRadius(12)
    }

    private func metaRow(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(CinemaPalette.mutedSlate)
                .frame(width: 68, alignment: .leading)
            Text(value)
                .font(.system(size: 12))
                .foregroundColor(CinemaPalette.pureFrost.opacity(0.92))
        }
    }

    private func synopsisSection(content: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nội dung phim")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(CinemaPalette.pureFrost)
            Text(content)
                .font(.system(size: 12.5))
                .foregroundColor(CinemaPalette.softSilver)
                .lineSpacing(3)
                .lineLimit(expandSynopsis ? nil : 4)
            if content.count > 160 {
                Button(expandSynopsis ? "Thu gọn" : "Xem thêm") {
                    withAnimation(.easeInOut(duration: 0.24)) {
                        expandSynopsis.toggle()
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(accent.primary)
            }
        }
    }

    private func episodesSection(movie: MovieDetail) -> some View {
        let safeServerIdx = min(max(selectedServerIndex, 0), movie.servers.count - 1)
        let server = movie.servers[safeServerIdx]
        let indexedEpisodes = Array(server.episodes.enumerated())
        let filtered = indexedEpisodes.filter { (_, ep) in
            let q = episodeQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return q.isEmpty || ep.name.lowercased().contains(q)
        }
        let displayed = reverseEpisodes ? Array(filtered.reversed()) : filtered
        let gridCols = Array(repeating: GridItem(.flexible(), spacing: 7), count: 4)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Danh sách tập (\(server.episodes.count))")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(CinemaPalette.pureFrost)
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
                        reverseEpisodes.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                        Text(reverseEpisodes ? "Mới nhất" : "Từ tập 1")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(accent.primary)
                }
            }

            // Server selector
            if movie.servers.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(Array(movie.servers.enumerated()), id: \.offset) { idx, srv in
                            let selected = idx == safeServerIdx
                            Button {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.78)) {
                                    selectedServerIndex = idx
                                    didSyncHistoryServer = true
                                }
                            } label: {
                                Text(srv.serverName)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(selected ? accent.onPrimary : CinemaPalette.softSilver)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(selected ? accent.primary : CinemaPalette.elevated)
                                    .cornerRadius(8)
                            }
                            .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.94))
                        }
                    }
                }
            }

            // Quick search episode if > 16 episodes
            if server.episodes.count > 16 {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundColor(isEpisodeSearchFocused ? accent.primary : CinemaPalette.mutedSlate)
                        TextField("Tìm số tập…", text: $episodeQuery)
                            .font(.system(size: 12.5))
                            .foregroundColor(CinemaPalette.pureFrost)
                            .submitLabel(.search)
                            .focused($isEpisodeSearchFocused)
                        if !episodeQuery.isEmpty {
                            Button { episodeQuery = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundColor(CinemaPalette.mutedSlate)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(CinemaPalette.elevated)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(isEpisodeSearchFocused ? accent.primary.opacity(0.6) : Color.clear, lineWidth: 1)
                    )
                    .cornerRadius(9)

                    if isEpisodeSearchFocused {
                        Button("Ẩn") {
                            isEpisodeSearchFocused = false
                            hideKeyboard()
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(accent.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(accent.primaryContainer)
                        .cornerRadius(9)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.28, dampingFraction: 0.8), value: isEpisodeSearchFocused)
            }

            LazyVGrid(columns: gridCols, spacing: 7) {
                ForEach(displayed, id: \.offset) { originalIndex, ep in
                    let isWatchedCurrent = history?.episodeSlug.caseInsensitiveCompare(ep.slug) == .orderedSame
                        || history?.episodeName.caseInsensitiveCompare(ep.name) == .orderedSame
                    Button {
                        isEpisodeSearchFocused = false
                        hideKeyboard()
                        let resumeMs = isWatchedCurrent ? (history?.positionMs ?? 0) : 0
                        appState.openPlayer(
                            movie: movie,
                            serverIndex: safeServerIdx,
                            episodeIndex: originalIndex,
                            resumePositionMs: resumeMs
                        )
                    } label: {
                        Text(ep.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(isWatchedCurrent ? accent.onPrimary : CinemaPalette.pureFrost)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(isWatchedCurrent ? accent.primary : CinemaPalette.elevated)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(isWatchedCurrent ? Color.clear : CinemaPalette.cardBorder, lineWidth: 0.7)
                            )
                            .cornerRadius(8)
                    }
                    .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.93))
                }
            }
        }
    }

    private func similarSection(movies: [MovieItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Phim tương tự")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 8) {
                    ForEach(movies) { item in
                        NavigationLink(destination: MovieDetailScreen(slug: item.slug)) {
                            MoviePosterCard(movie: item, width: LayoutMetrics.threeColumnPosterWidth)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
                .padding(.horizontal, LayoutMetrics.edgePadding)
            }
        }
    }

    private func loadDetail() async {
        uiState = .loading
        do {
            let detail = try await appState.repository.loadMovieDetail(
                configuredDomain: appState.settings.motchillDomain,
                slug: slug
            )
            if !didSyncHistoryServer, let hist = history, !detail.servers.isEmpty {
                let pref = min(max(hist.serverIndex, 0), detail.servers.count - 1)
                if findEpisodeIndex(in: detail.servers[pref].episodes, history: hist) != nil {
                    selectedServerIndex = pref
                } else if let other = detail.servers.firstIndex(where: { findEpisodeIndex(in: $0.episodes, history: hist) != nil }) {
                    selectedServerIndex = other
                }
            }
            uiState = .success(detail: detail, similarMovies: [], isLoadingSimilar: true)
            let similar = await appState.repository.loadSimilarMovies(
                configuredDomain: appState.settings.motchillDomain,
                movie: detail
            )
            uiState = .success(detail: detail, similarMovies: similar, isLoadingSimilar: false)
        } catch {
            uiState = .error(error.localizedDescription)
        }
    }

    private func findEpisodeIndex(in episodes: [EpisodeItem], history: WatchHistoryEntry?) -> Int? {
        guard let history = history else { return nil }
        return episodes.firstIndex {
            $0.slug.caseInsensitiveCompare(history.episodeSlug) == .orderedSame ||
            $0.name.caseInsensitiveCompare(history.episodeName) == .orderedSame
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
