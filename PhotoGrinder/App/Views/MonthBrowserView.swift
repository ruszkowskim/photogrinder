import Photos
import SwiftUI
import UIKit

private enum MonthFilterMode: String, CaseIterable, Identifiable {
    case all = "All"
    case toClean = "To Clean"
    case completed = "Completed"

    var id: String { rawValue }
}

private struct YearSection: Identifiable {
    let year: Int
    let title: String
    let buckets: [MonthBucket]

    var id: Int { year }
}

struct MonthBrowserView: View {
    @Bindable var photoService: PhotoLibraryService

    @State private var filterMode: MonthFilterMode = .all
    @State private var selectedDestination: DeckDestination?
    @State private var showTrashReview = false
    @State private var showSimilarScanner = false

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    private var filteredBuckets: [MonthBucket] {
        switch filterMode {
        case .all:
            return photoService.monthBuckets
        case .toClean:
            return photoService.monthBuckets.filter { !$0.isCompleted }
        case .completed:
            return photoService.monthBuckets.filter { $0.isCompleted }
        }
    }

    private var yearSections: [YearSection] {
        var grouped: [Int: [MonthBucket]] = [:]
        for bucket in filteredBuckets {
            grouped[bucket.yearMonth.year, default: []].append(bucket)
        }
        let sortedYears = grouped.keys.sorted { lhs, rhs in
            if lhs == 0 { return false }
            if rhs == 0 { return true }
            return lhs > rhs
        }
        return sortedYears.map { year in
            YearSection(
                year: year,
                title: year == 0 ? "Undated" : String(year),
                buckets: grouped[year] ?? []
            )
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ZStack(alignment: .bottom) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            statsHeader

                            if photoService.totalPhotoCount > 1 {
                                similarPhotosBanner
                            }

                            if !photoService.smartBuckets.isEmpty {
                                quickCleanSection
                            }

                            if photoService.authorizationStatus == .limited {
                                limitedAccessBanner
                            }

                            filterBar

                            if !yearSections.isEmpty {
                                yearJumpStrip(proxy: proxy)
                            }

                            if photoService.isIndexing && photoService.monthBuckets.isEmpty {
                                ProgressView("Indexing your iCloud Photos by month...")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 60)
                            } else if yearSections.isEmpty {
                                emptyStateView
                            } else {
                                LazyVStack(alignment: .leading, spacing: 22) {
                                    ForEach(yearSections) { section in
                                        VStack(alignment: .leading, spacing: 12) {
                                            HStack {
                                                Text(section.title)
                                                    .font(.title2.bold())
                                                Spacer()
                                                let yearCount = section.buckets.reduce(0) { $0 + $1.assetCount }
                                                Text(yearCount == 1 ? "1 photo" : "\(yearCount) photos")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                            .id(section.year)

                                            LazyVGrid(columns: columns, spacing: 12) {
                                                ForEach(section.buckets) { bucket in
                                                    Button {
                                                        selectedDestination = .month(bucket)
                                                    } label: {
                                                        MonthCardView(
                                                            bucket: bucket,
                                                            coverAsset: photoService.asset(forID: bucket.coverAssetID),
                                                            imageLoader: photoService.imageLoader
                                                        )
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, photoService.totalStagedTrashCount > 0 ? 96 : 24)
                    }
                    .refreshable {
                        await photoService.loadLibrary()
                    }

                    if photoService.totalStagedTrashCount > 0 {
                        reviewTrashFloatingBar
                    }
                }
            }
            .navigationTitle("PhotoGrinder")
            .navigationDestination(item: $selectedDestination) { destination in
                SwipeDeckView(
                    destination: destination,
                    photoService: photoService
                )
            }
            .sheet(isPresented: $showTrashReview) {
                TrashReviewView(
                    title: "All Staged Trash",
                    stagedIDs: photoService.progressStore.allStagedTrashIDs(),
                    photoService: photoService,
                    onRescue: { assetID in
                        photoService.rescueFromTrash(assetID: assetID)
                    },
                    onKeepAll: {
                        photoService.keepAllStagedTrash(for: nil)
                    },
                    onDeleted: { _ in }
                )
            }
            .sheet(isPresented: $showSimilarScanner) {
                NavigationStack {
                    SimilarPhotosView(
                        title: "Similar Photos",
                        items: photoService.recentAssets(limit: 250),
                        photoService: photoService
                    )
                }
            }
        }
    }

    private var quickCleanSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quick Clean")
                .font(.headline)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(photoService.smartBuckets) { bucket in
                        Button {
                            selectedDestination = .smart(bucket)
                        } label: {
                            SmartBucketCardView(
                                bucket: bucket,
                                coverAsset: bucket.coverAssetID.flatMap { photoService.asset(forID: $0) },
                                imageLoader: photoService.imageLoader
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var similarPhotosBanner: some View {
        Button {
            showSimilarScanner = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(Color.indigo.opacity(0.85), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Find Similar Photos")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text("On-device AI finds bursts & duplicates so you keep the sharpest shot")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(
                LinearGradient(
                    colors: [Color.indigo.opacity(0.22), Color.purple.opacity(0.14)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.indigo.opacity(0.35), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var statsHeader: some View {
        HStack(spacing: 12) {
            statPill(
                title: "Photos",
                value: "\(photoService.totalPhotoCount.formatted())",
                icon: "photo.on.rectangle"
            )
            statPill(
                title: "Deleted",
                value: "\(photoService.totalDeletedPhotos.formatted())",
                icon: "trash"
            )
            statPill(
                title: "Space Freed",
                value: ByteSizeFormatter.format(photoService.totalBytesFreed),
                icon: "sparkles"
            )
        }
    }

    private func statPill(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(.indigo)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var limitedAccessBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text("Limited photo access is active. Grant full access in Settings to browse all months.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .font(.caption.weight(.semibold))
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var filterBar: some View {
        Picker("Filter Months", selection: $filterMode) {
            ForEach(MonthFilterMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.segmented)
    }

    private func yearJumpStrip(proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(yearSections) { section in
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(section.year, anchor: .top)
                        }
                    } label: {
                        Text(section.title)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color(.tertiarySystemBackground), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(filterMode == .all ? "No Photos Found" : "No Months in \(filterMode.rawValue)")
                .font(.headline)
            Text("Pull down to refresh your library.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private var reviewTrashFloatingBar: some View {
        Button {
            showTrashReview = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "trash.fill")
                Text("Review & Delete (\(photoService.totalStagedTrashCount))")
                    .fontWeight(.semibold)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(Color.red, in: Capsule())
            .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
        }
        .padding(.bottom, 16)
    }
}

private struct SmartBucketCardView: View {
    let bucket: SmartBucket
    let coverAsset: PHAsset?
    let imageLoader: PhotoImageLoader

    @State private var thumbnail: UIImage?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    private var accentColor: Color {
        switch bucket.kind.accentName {
        case "orange": return .orange
        case "cyan": return .cyan
        case "purple": return .purple
        default: return .teal
        }
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color(.tertiarySystemBackground)
                .frame(width: 152, height: 108)
                .overlay {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .clipped()

            LinearGradient(
                colors: [.black.opacity(0.25), .black.opacity(0.86)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: bucket.kind.systemImage)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(accentColor.opacity(0.9), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Spacer()

                    if bucket.isCompleted {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else if bucket.trashedCount > 0 {
                        Text("\(bucket.trashedCount)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.9), in: Capsule())
                    }
                }

                Spacer()

                Text(bucket.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(bucket.assetCount == 1 ? "1 item" : "\(bucket.assetCount) items")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.82))
            }
            .padding(10)
        }
        .frame(width: 152, height: 108)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .onAppear(perform: loadCover)
        .onChange(of: bucket.coverAssetID) { _, _ in
            loadCover()
        }
        .onDisappear {
            imageLoader.cancelRequest(requestID)
            requestID = PHInvalidImageRequestID
        }
    }

    private func loadCover() {
        imageLoader.cancelRequest(requestID)
        guard let coverAsset else {
            thumbnail = nil
            return
        }
        requestID = imageLoader.requestThumbnail(
            for: coverAsset,
            targetSize: CGSize(width: 320, height: 240)
        ) { image in
            if let image {
                thumbnail = image
            }
        }
    }
}
