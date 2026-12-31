import SwiftUI

struct ExploreScreen: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.cinemaAccent) private var accent

    @State private var showFilterSheet = false
    @FocusState private var isSearchFocused: Bool

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: LayoutMetrics.gridSpacing),
        count: 3
    )

    private var activeFilterCount: Int {
        let s = appState.exploreUiState
        var count = 0
        if s.selectedCategory != "phim-moi-cap-nhat" && !s.selectedCategory.isEmpty { count += 1 }
        count += s.selectedGenres.count
        if !s.selectedCountry.isEmpty { count += 1 }
        if !s.selectedYear.isEmpty { count += 1 }
        return count
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 10) {
                searchAndFilterHeader

                    if appState.exploreUiState.query.isEmpty && activeFilterCount == 0 {
                        trendingKeywordsRow
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    } else if activeFilterCount > 0 && appState.exploreUiState.query.isEmpty {
                        activeFiltersRibbon
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    ScrollView(showsIndicators: false) {
                        let state = appState.exploreUiState
                        if state.isLoading {
                            PosterGridSkeleton(count: 12)
                                .padding(.top, 4)
                                .transition(.opacity)
                        } else if let err = state.errorMessage {
                            EmptyCinemaState(
                                icon: "exclamationmark.triangle",
                                title: "Không thể tải kết quả",
                                subtitle: err,
                                actionLabel: "Thử lại",
                                onAction: { appState.loadExplore(resetPage: true) }
                            )
                        } else if state.movies.isEmpty {
                            EmptyCinemaState(
                                icon: "magnifyingglass",
                                title: "Không tìm thấy phim phù hợp",
                                subtitle: "Hãy thử đổi từ khóa hoặc bớt điều kiện lọc.",
                                actionLabel: "Đặt lại bộ lọc",
                                onAction: {
                                    isSearchFocused = false
                                    appState.onExploreQueryChange("")
                                    appState.applyExploreFilters(categorySlug: "phim-moi-cap-nhat", genreSlugs: [], countrySlug: "", year: "")
                                }
                            )
                        } else {
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(state.movies) { movie in
                                    NavigationLink(destination: MovieDetailScreen(slug: movie.slug)) {
                                        MoviePosterCard(movie: movie, width: LayoutMetrics.threeColumnPosterWidth)
                                    }
                                    .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.955))
                                    .onAppear {
                                        if movie.slug == state.movies.last?.slug {
                                            appState.loadMoreExplore()
                                        }
                                    }
                                }
                            }
                            .padding(.horizontal, LayoutMetrics.edgePadding)
                            .padding(.top, 4)
                            .transition(.opacity)

                            if state.isLoadingMore {
                                ProgressView()
                                    .progressViewStyle(CircularProgressViewStyle(tint: accent.primary))
                                    .padding(.vertical, 16)
                            }
                        }
                        Spacer().frame(height: 10)
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 10)
                            .onChanged { _ in
                                if isSearchFocused {
                                    isSearchFocused = false
                                    hideKeyboard()
                                }
                            }
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(CinemaPalette.black.ignoresSafeArea())
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isSearchFocused)
            .animation(.easeInOut(duration: 0.2), value: appState.exploreUiState.isLoading)
            .navigationBarHidden(true)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Ẩn bàn phím") {
                        isSearchFocused = false
                        hideKeyboard()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(accent.primary)
                }
            }
            .sheet(isPresented: $showFilterSheet) {
                ExploreFilterSheet(
                    initialCategory: appState.exploreUiState.selectedCategory,
                    initialGenres: appState.exploreUiState.selectedGenres,
                    initialCountry: appState.exploreUiState.selectedCountry,
                    initialYear: appState.exploreUiState.selectedYear
                ) { cat, genres, country, year in
                    appState.applyExploreFilters(categorySlug: cat, genreSlugs: genres, countrySlug: country, year: year)
                }
                .environment(\.cinemaAccent, accent)
            }
        }
        .navigationViewStyle(.stack)
    }

    private var searchAndFilterHeader: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(isSearchFocused ? accent.primary : CinemaPalette.mutedSlate)
                TextField(
                    "Tìm phim, diễn viên, đạo diễn…",
                    text: Binding(
                        get: { appState.exploreUiState.query },
                        set: { appState.onExploreQueryChange($0) }
                    ),
                    onCommit: {
                        isSearchFocused = false
                        appState.submitExploreSearch()
                    }
                )
                .font(.system(size: 13.5))
                .foregroundColor(CinemaPalette.pureFrost)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .submitLabel(.search)
                .focused($isSearchFocused)

                if !appState.exploreUiState.query.isEmpty {
                    Button {
                        appState.onExploreQueryChange("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(CinemaPalette.mutedSlate)
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(CinemaPalette.elevated)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSearchFocused ? accent.primary.opacity(0.65) : CinemaPalette.cardBorder, lineWidth: isSearchFocused ? 1.2 : 0.8)
            )
            .cornerRadius(12)

            if isSearchFocused {
                Button {
                    isSearchFocused = false
                    hideKeyboard()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Ẩn")
                            .font(.system(size: 12.5, weight: .bold))
                    }
                    .foregroundColor(accent.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(accent.primaryContainer)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(accent.primary.opacity(0.4), lineWidth: 0.8)
                    )
                    .cornerRadius(12)
                }
                .buttonStyle(CinemaPressButtonStyle())
                .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                Button {
                    showFilterSheet = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        HStack(spacing: 4) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 14, weight: .semibold))
                            Text("Lọc")
                                .font(.system(size: 12.5, weight: .bold))
                        }
                        .foregroundColor(activeFilterCount > 0 ? accent.onPrimary : CinemaPalette.pureFrost)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(activeFilterCount > 0 ? accent.primary : CinemaPalette.elevated)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(activeFilterCount > 0 ? Color.clear : CinemaPalette.cardBorder, lineWidth: 0.8)
                        )
                        .cornerRadius(12)

                        if activeFilterCount > 0 {
                            Text("\(activeFilterCount)")
                                .font(.system(size: 9, weight: .black))
                                .foregroundColor(accent.primary)
                                .frame(width: 15, height: 15)
                                .background(CinemaPalette.pureFrost)
                                .clipShape(Circle())
                                .offset(x: 4, y: -4)
                                .transition(.scale)
                        }
                    }
                }
                .buttonStyle(CinemaPressButtonStyle())
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.horizontal, LayoutMetrics.edgePadding)
        .padding(.top, 10)
    }

    private var trendingKeywordsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(MotchillCatalogFilters.trendingKeywords, id: \.self) { kw in
                    Button {
                        isSearchFocused = false
                        hideKeyboard()
                        appState.onExploreQueryChange(kw)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "flame.fill")
                                .font(.system(size: 10))
                                .foregroundColor(accent.primary)
                            Text(kw)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(CinemaPalette.softSilver)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(CinemaPalette.surface)
                        .overlay(Capsule().stroke(CinemaPalette.cardBorder, lineWidth: 0.7))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.94))
                }
            }
            .padding(.horizontal, LayoutMetrics.edgePadding)
        }
    }

    private var activeFiltersRibbon: some View {
        let s = appState.exploreUiState
        let catLabel = MotchillCatalogFilters.categories.first { $0.slug == s.selectedCategory }?.label ?? ""
        let countryLabel = MotchillCatalogFilters.countries.first { $0.slug == s.selectedCountry }?.label ?? ""

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if s.selectedCategory != "phim-moi-cap-nhat" && !catLabel.isEmpty {
                    removableChip(label: catLabel) {
                        appState.applyExploreFilters(categorySlug: "phim-moi-cap-nhat", genreSlugs: s.selectedGenres, countrySlug: s.selectedCountry, year: s.selectedYear)
                    }
                }
                ForEach(s.selectedGenres, id: \.self) { gSlug in
                    let gLabel = MotchillCatalogFilters.genres.first { $0.slug == gSlug }?.label ?? gSlug
                    removableChip(label: gLabel) {
                        appState.applyExploreFilters(
                            categorySlug: s.selectedCategory,
                            genreSlugs: s.selectedGenres.filter { $0 != gSlug },
                            countrySlug: s.selectedCountry,
                            year: s.selectedYear
                        )
                    }
                }
                if !s.selectedCountry.isEmpty && !countryLabel.isEmpty {
                    removableChip(label: countryLabel) {
                        appState.applyExploreFilters(categorySlug: s.selectedCategory, genreSlugs: s.selectedGenres, countrySlug: "", year: s.selectedYear)
                    }
                }
                if !s.selectedYear.isEmpty {
                    removableChip(label: s.selectedYear) {
                        appState.applyExploreFilters(categorySlug: s.selectedCategory, genreSlugs: s.selectedGenres, countrySlug: s.selectedCountry, year: "")
                    }
                }
                Button("Xóa hết") {
                    appState.applyExploreFilters(categorySlug: "phim-moi-cap-nhat", genreSlugs: [], countrySlug: "", year: "")
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(CinemaPalette.errorRed)
                .padding(.horizontal, 6)
            }
            .padding(.horizontal, LayoutMetrics.edgePadding)
        }
    }

    private func removableChip(label: String, onRemove: @escaping () -> Void) -> some View {
        Button(action: onRemove) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundColor(accent.primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(accent.primaryContainer)
            .overlay(Capsule().stroke(accent.primary.opacity(0.45), lineWidth: 0.7))
            .clipShape(Capsule())
        }
        .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.94))
    }
}

private struct ExploreFilterSheet: View {
    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.cinemaAccent) private var accent

    @State private var category: String
    @State private var selectedGenres: Set<String>
    @State private var country: String
    @State private var year: String

    let onApply: (String, [String], String, String) -> Void

    init(
        initialCategory: String,
        initialGenres: [String],
        initialCountry: String,
        initialYear: String,
        onApply: @escaping (String, [String], String, String) -> Void
    ) {
        _category = State(initialValue: initialCategory)
        _selectedGenres = State(initialValue: Set(initialGenres))
        _country = State(initialValue: initialCountry)
        _year = State(initialValue: initialYear)
        self.onApply = onApply
    }

    private let chipColumns = Array(repeating: GridItem(.flexible(), spacing: 7), count: 3)

    var body: some View {
        NavigationView {
            ZStack {
                CinemaPalette.black.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        filterSection(title: "Danh mục", options: MotchillCatalogFilters.categories) { slug in
                            category == slug
                        } onSelect: { slug in
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) { category = slug }
                        }

                        VStack(alignment: .leading, spacing: 9) {
                            Text("Thể loại (chọn nhiều)")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(CinemaPalette.pureFrost)
                            LazyVGrid(columns: chipColumns, spacing: 7) {
                                ForEach(MotchillCatalogFilters.genres) { opt in
                                    let isSelected = opt.slug.isEmpty ? selectedGenres.isEmpty : selectedGenres.contains(opt.slug)
                                    filterChip(label: opt.label, selected: isSelected) {
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) {
                                            if opt.slug.isEmpty {
                                                selectedGenres.removeAll()
                                            } else if selectedGenres.contains(opt.slug) {
                                                selectedGenres.remove(opt.slug)
                                            } else {
                                                selectedGenres.insert(opt.slug)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        filterSection(title: "Quốc gia", options: MotchillCatalogFilters.countries) { slug in
                            country == slug
                        } onSelect: { slug in
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) { country = slug }
                        }

                        filterSection(title: "Năm phát hành", options: MotchillCatalogFilters.years) { slug in
                            year == slug
                        } onSelect: { slug in
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.78)) { year = slug }
                        }
                    }
                    .padding(14)
                    .padding(.bottom, 16)
                }
            }
            .navigationTitle("Bộ lọc nâng cao")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đặt lại") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            category = "phim-moi-cap-nhat"
                            selectedGenres.removeAll()
                            country = ""
                            year = ""
                        }
                    }
                    .foregroundColor(CinemaPalette.softSilver)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Áp dụng") {
                        onApply(category, Array(selectedGenres).sorted(), country, year)
                        presentationMode.wrappedValue.dismiss()
                    }
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(accent.primary)
                }
            }
        }
        .navigationViewStyle(.stack)
        .preferredColorScheme(.dark)
    }

    private func filterSection(
        title: String,
        options: [FilterOption],
        isSelected: @escaping (String) -> Bool,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(CinemaPalette.pureFrost)
            LazyVGrid(columns: chipColumns, spacing: 7) {
                ForEach(options) { opt in
                    filterChip(label: opt.label, selected: isSelected(opt.slug)) {
                        onSelect(opt.slug)
                    }
                }
            }
        }
    }

    private func filterChip(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(selected ? accent.onPrimary : CinemaPalette.softSilver)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(selected ? accent.primary : CinemaPalette.elevated)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(selected ? Color.clear : CinemaPalette.cardBorder, lineWidth: 0.7)
                )
                .cornerRadius(9)
        }
        .buttonStyle(CinemaPressButtonStyle(scaleAmount: 0.94))
    }
}
