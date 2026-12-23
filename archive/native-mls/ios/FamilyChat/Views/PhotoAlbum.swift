// 사진 묶음 말풍선(오너 요청 2026-12-14): 연달아 온 사진(Core `PhotoAlbums`)을 말풍선 하나에 앞 4장까지 미리보기로 그린다 —
// 넘치는 장 수는 마지막 칸에 「+N」. 말풍선을 누르면 묶음의 사진 전체를 격자로 보는 창이 뜨고, 거기서 한 장을 누르면 종전 전체 화면 보기
// (`ImageViewer` — 좌우로 밀면 방의 다른 사진으로 넘어간다, #960)가 그 사진으로 열린다.
// 칸의 준비물은 낱장 사진 말풍선과 같은 캐시(`AttachmentPreviewCache`)를 쓴다 — 묶음이 풀리거나(앞뒤 글이 바뀜) 다시 그려져도 다시 받지 않는다.
// 말풍선 크기는 장 수로만 정해진다(사진 비와 무관) — 칸이 로딩 전후로 같은 자리라 행 높이가 바뀌지 않는다(#647 과 같은 이유).
import SwiftUI
import FamilyMLSCore

/// 묶음 칸 하나의 준비물 읽기 — `AttachmentBubble` 의 읽기(v1 = 저장소 재시도 · file-v2 = blob 받기·복호화)와 같은 경로·같은 캐시.
@MainActor
enum PhotoAlbumLoader {
    static func preview(model: AppModel, record: MessageRecord, scale: CGFloat) async -> AttachmentPreview? {
        if let cached = AttachmentPreviewCache.shared.preview(room: record.room, seq: record.seq) { return cached }
        if record.kind == .fileV2 {
            guard let bytes = try? await model.fileV2Bytes(room: record.room, seq: record.seq), !Task.isCancelled else { return nil }
            let name = model.fileV2Descriptor(room: record.room, seq: record.seq)?.name
            return await AttachmentPreviewCache.shared.prepare(record: AttachmentBubble.shownRecord(record, bytes: bytes), bytes: bytes,
                                                               scale: scale, nameHint: name)
        }
        for attempt in 0..<AttachmentBubble.readAttempts {
            if let data = model.attachment(room: record.room, seq: record.seq) {
                return await AttachmentPreviewCache.shared.prepare(record: record, bytes: data, scale: scale)
            }
            if attempt + 1 < AttachmentBubble.readAttempts { try? await Task.sleep(nanoseconds: 700_000_000) }
            if Task.isCancelled { return nil }
        }
        return nil
    }
}

/// 묶음 안 사진 한 칸(말풍선·격자 창 공용): 캐시에 있으면 첫 프레임부터, 없으면 보일 때 읽는다. 크기는 부모가 정한다(채워서 자른다).
struct PhotoAlbumTile: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.displayScale) private var displayScale
    @Environment(\.hande) private var p
    let item: AppModel.TimelineItem
    var onLoaded: () -> Void = {}
    @State private var preview: AttachmentPreview?
    @State private var failed = false

    init(item: AppModel.TimelineItem, onLoaded: @escaping () -> Void = {}) {
        self.item = item
        self.onLoaded = onLoaded
        _preview = State(initialValue: AttachmentPreviewCache.shared.preview(room: item.record.room, seq: item.record.seq))
    }

    var body: some View {
        ZStack {
            p.surface2
            if let thumbnail = preview?.thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFill()
            } else if failed || preview != nil {
                // 읽지 못했거나 사진이 아니었다(힌트만 image/*) — 자리만 지킨다. 낱장으로 열면 말풍선이 사유·다시 시도를 보인다.
                HandeLineIcon(.photo, size: 26).foregroundStyle(p.text2)
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .task(id: item.id) {
            guard preview == nil else { return }
            if let loaded = await PhotoAlbumLoader.preview(model: model, record: item.record, scale: displayScale) {
                preview = loaded
                onLoaded()
            } else if !Task.isCancelled {
                failed = true
            }
        }
    }
}

/// 묶음 말풍선 — 2장: 나란히 · 3장: 위 1 넓게 + 아래 2 · 4장 이상: 2×2(넘치면 넷째 칸에 「+N」). 폭은 낱장 사진 말풍선의 최대 폭과 같다.
struct PhotoAlbumBubble: View {
    @EnvironmentObject private var model: AppModel
    let items: [AppModel.TimelineItem]
    var onLoaded: () -> Void = {}
    @State private var showAll = false

    static let width: CGFloat = AttachmentThumbnail.maxWidth
    static let spacing: CGFloat = 2

    /// 칸 배치(줄마다 items 의 번호). 미리보기는 앞 `PhotoAlbums.previewCount` 장.
    static func rows(count: Int) -> [[Int]] {
        switch min(count, PhotoAlbums.previewCount) {
        case 0, 1: return [[0]]
        case 2: return [[0, 1]]
        case 3: return [[0], [1, 2]]
        default: return [[0, 1], [2, 3]]
        }
    }

    /// 폭 `width` 일 때 줄 높이 — 한 칸 줄은 폭의 절반, 두 칸 줄은 정사각형 칸.
    static func rowHeight(_ row: [Int], width: CGFloat) -> CGFloat {
        row.count == 1 ? width / 2 : (width - spacing) / 2
    }

    static func height(count: Int, width: CGFloat) -> CGFloat {
        let rows = rows(count: count)
        return rows.reduce(0) { $0 + rowHeight($1, width: width) } + spacing * CGFloat(max(0, rows.count - 1))
    }

    private var more: Int { max(0, items.count - PhotoAlbums.previewCount) }

    var body: some View {
        // 좁은 화면에서는 낱장 사진처럼 같은 비로 줄어든다 — 칸 크기는 실제 폭으로 다시 잰다.
        Color.clear
            .aspectRatio(Self.width / Self.height(count: items.count, width: Self.width), contentMode: .fit)
            .frame(maxWidth: Self.width)
            .overlay(GeometryReader { geo in grid(width: geo.size.width) })
            .clipShape(RoundedRectangle(cornerRadius: AttachmentThumbnail.cornerRadius))
            .contentShape(RoundedRectangle(cornerRadius: AttachmentThumbnail.cornerRadius))
            .onTapGesture { open() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Strings.photoAlbumLabel(items.count))
            .accessibilityHint(Strings.photoAlbumHint)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("photo-album")
            .sheet(isPresented: $showAll, onDismiss: {
                // 사진 보기와 같은 #497 규칙: 창이 떠 있는 동안 밑의 방 화면이 "나갔다"로 보지 않게, 닫힌 뒤(다음 런루프)에 내린다.
                DispatchQueue.main.async { PhotoViewerPresence.active = false }
            }) {
                PhotoAlbumSheet(items: items).environmentObject(model)
            }
    }

    private func grid(width: CGFloat) -> some View {
        VStack(spacing: Self.spacing) {
            ForEach(Self.rows(count: items.count), id: \.self) { row in
                HStack(spacing: Self.spacing) {
                    ForEach(row, id: \.self) { index in
                        PhotoAlbumTile(item: items[index], onLoaded: onLoaded)
                            .frame(width: row.count == 1 ? width : (width - Self.spacing) / 2, height: Self.rowHeight(row, width: width))
                            .overlay {
                                if index == PhotoAlbums.previewCount - 1, more > 0 {
                                    ZStack {
                                        Color.black.opacity(0.45)
                                        Text(Strings.photoAlbumMore(more)).font(.title2.weight(.semibold)).foregroundStyle(.white)
                                    }
                                }
                            }
                    }
                }
            }
        }
    }

    private func open() {
        PhotoViewerPresence.active = true
        showAll = true
    }
}

/// 묶음 전체 보기 창: 사진 격자(정사각형 칸, 3열). 한 장을 누르면 종전 전체 화면 보기로 연다.
struct PhotoAlbumSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    let items: [AppModel.TimelineItem]
    @State private var viewer: ViewerPhoto?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(items) { item in
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(PhotoAlbumTile(item: item))
                            .clipped()
                            .contentShape(Rectangle())
                            .onTapGesture { Task { await open(item) } }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Strings.attachmentImage)
                            .accessibilityAddTraits(.isButton)
                    }
                }
            }
            .navigationTitle(Strings.photoAlbumLabel(items.count))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Strings.close) { dismiss() } }
            }
        }
        .fullScreenCover(item: $viewer) { photo in
            if let room = items.first?.record.room {
                ImageViewer(photo: photo, pager: PhotoPager(model: model, room: room, scale: displayScale))
            }
        }
    }

    /// 전체 화면용 원본을 연다(사진 넘기기와 같은 읽기 — 공유 파일이 있으면 그것, 없으면 받는다). 사진으로 열 수 없으면 아무것도 하지 않는다.
    private func open(_ item: AppModel.TimelineItem) async {
        let pager = PhotoPager(model: model, room: item.record.room, scale: displayScale)
        if let photo = await pager.open(item.record) { viewer = photo }
    }
}
