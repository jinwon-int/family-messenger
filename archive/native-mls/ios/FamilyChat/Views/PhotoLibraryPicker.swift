// 사진 보관함 선택 창(오너 요청 2026-12-14 「사진 선택 창에서 드래그로 선택」 — 결정 `드래그 선택 창 착수`).
// iOS 시스템 선택 창(PHPicker)은 끌어서 여러 장 고르기를 켤 공개 API 가 없고(오너 실기기: 한 손가락·두 손가락 끌기 모두 안 됨),
// 그래서 앱이 보관함 사진을 직접 격자로 그린다. 사진 보관함 **읽기** 권한(NSPhotoLibraryUsageDescription)이 필요하다:
//   · 허용·「선택한 사진만」 → 이 창. 「선택한 사진만」이면 위에 「더 고르기」(시스템의 제한 접근 선택 창).
//   · 거절·제한(보호자 설정) → 종전 시스템 선택 창(RoomView `.photosPicker`) — 사진 보내기는 계속 된다.
// 동영상도 고른다(오너 요청 2026-12-27): 칸 왼쪽 아래에 길이가 보이고, 보내기 전에 `VideoPreparer` 가 mp4 로 바꾼다.
// 사진은 기기 안에서 격자로만 보여 준다. 고른 사진만 종전처럼 한 장씩 읽어(`PhotoBatch`) 그 대화에 E2EE 로 보낸다.
//
// 조작(사진 앱과 같은 방식): 누르기 = 토글(오른쪽 위 원에 고른 순서 번호) · **옆으로** 끌기 = 시작 칸부터 손가락 칸까지 고르기
// (고른 칸에서 시작하면 빼기) · 위아래로 끌기 = 스크롤. 끄는 동안 위·아래 끝에 닿으면 저절로 스크롤한다. 선택 규칙은 Core `PickerSelection`.
import SwiftUI
import UIKit
import Photos
import PhotosUI
import FamilyMLSCore

/// 「사진·동영상 보내기」가 띄울 창 — 사진 보관함 권한 상태로 정한다.
enum PhotoLibraryAccess {
    enum Route: Equatable {
        /// 이 앱의 보관함 선택 창(끌어서 고르기).
        case library
        /// 종전 시스템 선택 창(권한 없이 사용자가 고른 사진만).
        case system
        /// 아직 묻지 않았다 — 묻고 나서 정한다.
        case ask
    }

    static func route(_ status: PHAuthorizationStatus) -> Route {
        switch status {
        case .authorized, .limited: return .library
        case .notDetermined: return .ask
        case .denied, .restricted: return .system
        @unknown default: return .system
        }
    }

    static var status: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }
    static func request() async -> PHAuthorizationStatus { await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
}

/// 고른 사진의 원본 읽기.
enum PhotoLibraryLoader {
    /// 원본 바이트(HEIC·JPEG 등, 방향은 EXIF 그대로) — iCloud 에만 있으면 받는다. 실패하면 nil(`PhotoBatch` 가 「읽지 못함」으로 센다).
    static func data(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat   // 결과 처리기를 한 번만 부른다
            options.version = .current
            options.isSynchronous = false
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
    }

    /// 식별자 → 사진(그 순서 그대로). 보관함에서 사라진 것은 빠진다.
    static func assets(_ identifiers: [String]) -> [PHAsset] {
        guard !identifiers.isEmpty else { return [] }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        var byID: [String: PHAsset] = [:]
        fetched.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
        return identifiers.compactMap { byID[$0] }
    }
}

/// SwiftUI 시트 안에 띄우는 선택 창. `onFinish` = 고른 사진(고른 순서) — 빈 배열이면 취소. 시트를 끌어 내려 닫으면 부르지 않는다.
struct PhotoLibraryPickerView: UIViewControllerRepresentable {
    let limit: Int
    let tint: UIColor
    /// 고른 순서 숫자의 글자색(`tint` 면 위).
    let onTint: UIColor
    let onFinish: ([PHAsset]) -> Void

    func makeUIViewController(context: Context) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: PhotoLibraryPickerController(limit: limit, tint: tint, onTint: onTint, onFinish: onFinish))
        navigation.view.tintColor = tint
        return navigation
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}

final class PhotoLibraryPickerController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate,
    UICollectionViewDataSourcePrefetching, UIGestureRecognizerDelegate, PHPhotoLibraryChangeObserver {

    static let spacing: CGFloat = 2
    /// 끄는 동안 이 높이(pt) 안쪽으로 손가락이 들어가면 그쪽으로 저절로 스크롤한다(끝에 가까울수록 빠르게).
    static let edgeZone: CGFloat = 72
    static let maxScrollSpeed: CGFloat = 1100   // pt/s
    static let thumbnailOptions: PHImageRequestOptions = {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return options
    }()

    private let limit: Int
    private let tint: UIColor
    private let onTint: UIColor
    private let onFinish: ([PHAsset]) -> Void
    private var selection: PickerSelection<String>
    private var photos: PHFetchResult<PHAsset>
    private let imageManager = PHCachingImageManager()
    private let layout = UICollectionViewFlowLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private lazy var sendButton = UIBarButtonItem(title: Strings.libraryPickerSend(0), style: .done, target: self, action: #selector(sendTapped))
    private let limitedBar = UIView()
    private let emptyLabel = UILabel()
    private let toastBox = UIView()
    private let toastLabel = UILabel()
    private var toastToken = 0
    private var lastWidth: CGFloat = 0
    private var columns = 4
    private var thumbnailSize = CGSize(width: 200, height: 200)
    private var finished = false

    // 끌어서 고르기
    private let dragPan = UIPanGestureRecognizer()
    private var drag: PickerSelection<String>.Drag?
    private var dragStart = 0
    private var dragCurrent = 0
    /// 마지막 손가락 위치(이 컨트롤러 view 좌표 — 저절로 스크롤해도 화면 위 자리는 같다).
    private var dragLocation: CGPoint = .zero
    private var warnedFull = false
    private var displayLink: CADisplayLink?
    private var lastTick: CFTimeInterval = 0

    init(limit: Int, tint: UIColor, onTint: UIColor, onFinish: @escaping ([PHAsset]) -> Void) {
        self.limit = limit
        self.tint = tint
        self.onTint = onTint
        self.onFinish = onFinish
        selection = PickerSelection(limit: limit)
        photos = Self.fetchPhotos()
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    /// 보관함의 사진과 동영상, 최근 것이 위.
    static func fetchPhotos() -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        return PHAsset.fetchAssets(with: options)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: Strings.libraryPickerCancel, style: .plain, target: self, action: #selector(cancelTapped))
        navigationItem.rightBarButtonItem = sendButton

        layout.minimumInteritemSpacing = Self.spacing
        layout.minimumLineSpacing = Self.spacing
        grid.backgroundColor = .systemBackground
        grid.alwaysBounceVertical = true
        grid.register(PhotoLibraryCell.self, forCellWithReuseIdentifier: PhotoLibraryCell.reuseID)
        grid.dataSource = self
        grid.delegate = self
        grid.prefetchDataSource = self
        grid.accessibilityIdentifier = "library-picker-grid"

        emptyLabel.text = Strings.libraryPickerEmpty
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        grid.backgroundView = emptyLabel

        buildLimitedBar()
        let stack = UIStackView(arrangedSubviews: [limitedBar, grid])
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        buildToast()

        // 옆으로 시작한 끌기만 고르기 — 세로로 시작하면 이 제스처가 실패하고 격자가 스크롤한다.
        dragPan.addTarget(self, action: #selector(handleDrag(_:)))
        dragPan.delegate = self
        dragPan.maximumNumberOfTouches = 1
        grid.addGestureRecognizer(dragPan)
        grid.panGestureRecognizer.require(toFail: dragPan)

        PHPhotoLibrary.shared().register(self)
        refreshChrome()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = grid.bounds.width
        guard width > 0, width != lastWidth else { return }
        lastWidth = width
        columns = max(4, Int(width / 110))
        let side = ((width - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down)
        layout.itemSize = CGSize(width: side, height: side)
        let scale = traitCollection.displayScale
        thumbnailSize = CGSize(width: side * scale, height: side * scale)
        imageManager.stopCachingImagesForAllAssets()
        layout.invalidateLayout()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopAutoScroll()
    }

    // MARK: 격자

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { photos.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let dequeued = collectionView.dequeueReusableCell(withReuseIdentifier: PhotoLibraryCell.reuseID, for: indexPath)
        guard let cell = dequeued as? PhotoLibraryCell, indexPath.item < photos.count else { return dequeued }
        let asset = photos.object(at: indexPath.item)
        cell.show(asset: asset, manager: imageManager, size: thumbnailSize)
        configure(cell, id: asset.localIdentifier)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        imageManager.startCachingImages(for: assets(at: indexPaths), targetSize: thumbnailSize, contentMode: .aspectFill,
                                        options: Self.thumbnailOptions)
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        imageManager.stopCachingImages(for: assets(at: indexPaths), targetSize: thumbnailSize, contentMode: .aspectFill,
                                       options: Self.thumbnailOptions)
    }

    /// 누르기 = 토글. 격자 자체의 선택 상태는 쓰지 않는다(번호·순서는 `selection`).
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard indexPath.item < photos.count else { return false }
        if !selection.toggle(id(at: indexPath.item)) { warnFull() }
        selectionChanged()
        return false
    }

    private func assets(at indexPaths: [IndexPath]) -> [PHAsset] {
        indexPaths.compactMap { $0.item < photos.count ? photos.object(at: $0.item) : nil }
    }

    private func id(at index: Int) -> String { photos.object(at: index).localIdentifier }

    private func configure(_ cell: PhotoLibraryCell, id: String) {
        cell.setState(number: selection.number(of: id), dimmed: selection.isFull && !selection.contains(id), tint: tint, onTint: onTint)
    }

    private func selectionChanged() {
        for case let cell as PhotoLibraryCell in grid.visibleCells {
            if let id = cell.assetID { configure(cell, id: id) }
        }
        refreshChrome()
    }

    private func refreshChrome() {
        title = selection.count > 0 ? Strings.libraryPickerCount(selection.count, limit) : Strings.libraryPickerTitle
        sendButton.title = Strings.libraryPickerSend(selection.count)
        sendButton.isEnabled = selection.count > 0
        limitedBar.isHidden = PHPhotoLibrary.authorizationStatus(for: .readWrite) != .limited
        emptyLabel.isHidden = photos.count > 0
    }

    // MARK: 끌어서 고르기

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === dragPan else { return true }
        let moved = dragPan.translation(in: grid)
        guard abs(moved.x) > abs(moved.y) else { return false }   // 세로 = 스크롤
        return grid.indexPathForItem(at: dragStartPoint()) != nil
    }

    /// 손가락이 처음 닿은 자리(격자 좌표) — 제스처는 몇 pt 움직인 뒤에 시작되므로 그만큼 되돌린다.
    private func dragStartPoint() -> CGPoint {
        let location = dragPan.location(in: grid)
        let moved = dragPan.translation(in: grid)
        return CGPoint(x: location.x - moved.x, y: location.y - moved.y)
    }

    @objc private func handleDrag(_ pan: UIPanGestureRecognizer) {
        dragLocation = pan.location(in: view)
        switch pan.state {
        case .began:
            guard let start = grid.indexPathForItem(at: dragStartPoint()) ?? grid.indexPathForItem(at: pan.location(in: grid)),
                  start.item < photos.count else { return }
            dragStart = start.item
            dragCurrent = start.item
            drag = selection.beginDrag(on: id(at: start.item))
            warnedFull = false
            updateDragTarget()
            startAutoScroll()
        case .changed:
            updateDragTarget()
        default:
            drag = nil
            stopAutoScroll()
        }
    }

    /// 손가락 칸까지 범위를 다시 적용한다(Core `PickerSelection.applyDrag` — 매번 끌기 시작 때의 선택에서 계산).
    private func updateDragTarget() {
        guard let drag, photos.count > 0 else { return }
        if let index = itemIndex(near: view.convert(dragLocation, to: grid)) { dragCurrent = index }
        let start = min(dragStart, photos.count - 1)
        let step = dragCurrent >= start ? 1 : -1
        let span = stride(from: start, through: dragCurrent, by: step).lazy.map { self.id(at: $0) }
        if selection.applyDrag(drag, over: span), !warnedFull {
            warnedFull = true
            warnFull()
        }
        selectionChanged()
    }

    /// 격자 좌표의 칸 번호. 칸 사이 틈·격자 끝 밖이면 칸 크기로 계산해 가장 가까운 칸.
    private func itemIndex(near point: CGPoint) -> Int? {
        guard photos.count > 0 else { return nil }
        if let indexPath = grid.indexPathForItem(at: point) { return indexPath.item }
        let pitch = layout.itemSize.width + Self.spacing
        guard pitch > Self.spacing else { return nil }
        let column = min(columns - 1, max(0, Int(point.x / pitch)))
        let row = max(0, Int((point.y - layout.sectionInset.top) / (layout.itemSize.height + Self.spacing)))
        return min(photos.count - 1, row * columns + column)
    }

    private func startAutoScroll() {
        guard displayLink == nil else { return }
        lastTick = 0
        let link = CADisplayLink(target: self, selector: #selector(autoScrollTick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopAutoScroll() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func autoScrollTick(_ link: CADisplayLink) {
        guard drag != nil else { stopAutoScroll(); return }
        let elapsed = lastTick == 0 ? 0 : link.timestamp - lastTick
        lastTick = link.timestamp
        let visible = grid.convert(grid.bounds, to: view)
        let y = dragLocation.y
        var speed: CGFloat = 0
        if y < visible.minY + Self.edgeZone {
            speed = -Self.maxScrollSpeed * min(1, (visible.minY + Self.edgeZone - y) / Self.edgeZone)
        } else if y > visible.maxY - Self.edgeZone {
            speed = Self.maxScrollSpeed * min(1, (y - (visible.maxY - Self.edgeZone)) / Self.edgeZone)
        }
        guard speed != 0, elapsed > 0 else { return }
        let inset = grid.adjustedContentInset
        let top = -inset.top
        let bottom = max(top, grid.contentSize.height + inset.bottom - grid.bounds.height)
        let next = min(bottom, max(top, grid.contentOffset.y + speed * CGFloat(elapsed)))
        guard next != grid.contentOffset.y else { return }
        grid.contentOffset = CGPoint(x: grid.contentOffset.x, y: next)
        updateDragTarget()
    }

    // MARK: 상한 안내

    private func warnFull() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        showToast(Strings.libraryPickerFull(limit))
    }

    private func buildToast() {
        toastBox.backgroundColor = UIColor.black.withAlphaComponent(0.75)
        toastBox.layer.cornerRadius = 16
        toastBox.alpha = 0
        toastBox.isUserInteractionEnabled = false
        toastLabel.textColor = .white
        toastLabel.font = .preferredFont(forTextStyle: .footnote)
        toastLabel.numberOfLines = 0
        toastLabel.textAlignment = .center
        for subview in [toastBox, toastLabel] { subview.translatesAutoresizingMaskIntoConstraints = false }
        toastBox.addSubview(toastLabel)
        view.addSubview(toastBox)
        NSLayoutConstraint.activate([
            toastLabel.leadingAnchor.constraint(equalTo: toastBox.leadingAnchor, constant: 14),
            toastLabel.trailingAnchor.constraint(equalTo: toastBox.trailingAnchor, constant: -14),
            toastLabel.topAnchor.constraint(equalTo: toastBox.topAnchor, constant: 8),
            toastLabel.bottomAnchor.constraint(equalTo: toastBox.bottomAnchor, constant: -8),
            toastBox.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastBox.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            toastBox.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -20),
        ])
    }

    private func showToast(_ text: String) {
        toastToken += 1
        let token = toastToken
        toastLabel.text = text
        UIAccessibility.post(notification: .announcement, argument: text)
        UIView.animate(withDuration: 0.15) { self.toastBox.alpha = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.toastToken == token else { return }
            UIView.animate(withDuration: 0.3) { self.toastBox.alpha = 0 }
        }
    }

    // MARK: 「선택한 사진만」 허용

    private func buildLimitedBar() {
        let label = UILabel()
        label.text = Strings.libraryPickerLimited
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        let button = UIButton(type: .system)
        button.setTitle(Strings.libraryPickerMore, for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .footnote)
        button.addTarget(self, action: #selector(manageLimited), for: .touchUpInside)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [label, button])
        row.axis = .horizontal
        row.spacing = 8
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        limitedBar.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: limitedBar.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: limitedBar.layoutMarginsGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: limitedBar.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: limitedBar.bottomAnchor, constant: -6),
        ])
    }

    @objc private func manageLimited() {
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: self)
    }

    /// 보관함이 바뀌었다(제한 접근에서 사진을 더 골랐거나, 사진 앱에서 지웠거나) — 다시 읽고, 사라진 사진은 선택에서 뺀다.
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { [weak self] in self?.applyLibraryChange(changeInstance) }
    }

    private func applyLibraryChange(_ change: PHChange) {
        guard let details = change.changeDetails(for: photos) else { refreshChrome(); return }
        photos = details.fetchResultAfterChanges
        let present = Set(PhotoLibraryLoader.assets(selection.order).map(\.localIdentifier))
        selection.keepOnly { present.contains($0) }
        drag = nil
        stopAutoScroll()
        imageManager.stopCachingImagesForAllAssets()
        grid.reloadData()
        refreshChrome()
    }

    // MARK: 끝내기

    @objc private func cancelTapped() { finish([]) }

    @objc private func sendTapped() { finish(PhotoLibraryLoader.assets(selection.order)) }

    private func finish(_ assets: [PHAsset]) {
        guard !finished else { return }
        finished = true
        stopAutoScroll()
        onFinish(assets)
    }
}

/// 격자 한 칸: 사진(채워서 자름) + 오른쪽 위 원(고르면 불빛 바탕에 번호) + 상한에서 못 고르는 칸은 흐림.
final class PhotoLibraryCell: UICollectionViewCell {
    static let reuseID = "PhotoLibraryCell"
    static let badgeSize: CGFloat = 24

    private let imageView = UIImageView()
    private let dimView = UIView()
    private let badge = UILabel()
    /// 동영상의 길이(왼쪽 아래). 사진이면 숨긴다.
    private let length = UILabel()
    private(set) var assetID: String?
    private var requestID: PHImageRequestID?
    private weak var manager: PHImageManager?

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .secondarySystemFill
        dimView.backgroundColor = UIColor.white.withAlphaComponent(0.55)
        dimView.isHidden = true
        badge.textAlignment = .center
        badge.font = .systemFont(ofSize: 13, weight: .bold)
        badge.textColor = .white
        badge.layer.cornerRadius = Self.badgeSize / 2
        badge.layer.borderWidth = 1.5
        badge.layer.borderColor = UIColor.white.cgColor
        badge.clipsToBounds = true
        length.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        length.textColor = .white
        length.layer.shadowColor = UIColor.black.cgColor   // 밝은 장면 위에서도 읽히게
        length.layer.shadowOpacity = 0.9
        length.layer.shadowRadius = 2
        length.layer.shadowOffset = .zero
        length.isHidden = true
        for subview in [imageView, dimView, badge, length] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            dimView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            dimView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            dimView.topAnchor.constraint(equalTo: contentView.topAnchor),
            dimView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            badge.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            badge.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -5),
            badge.widthAnchor.constraint(equalToConstant: Self.badgeSize),
            badge.heightAnchor.constraint(equalToConstant: Self.badgeSize),
            length.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
            length.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
        ])
        isAccessibilityElement = true
        accessibilityHint = Strings.libraryPickerItemHint
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        if let requestID { manager?.cancelImageRequest(requestID) }
        requestID = nil
        imageView.image = nil
        assetID = nil
    }

    func show(asset: PHAsset, manager: PHCachingImageManager, size: CGSize) {
        let id = asset.localIdentifier
        assetID = id
        self.manager = manager
        let video = asset.mediaType == .video
        length.text = video ? Strings.videoLength(asset.duration) : nil
        length.isHidden = !video
        accessibilityLabel = video ? "\(Strings.attachmentVideo), \(Strings.videoLength(asset.duration))" : Strings.attachmentImage
        requestID = manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill,
                                         options: PhotoLibraryPickerController.thumbnailOptions) { [weak self] image, _ in
            // 비동기 요청의 결과는 메인 스레드로 온다. 그사이 칸이 다른 사진으로 재사용됐으면 버린다.
            guard let self, self.assetID == id, let image else { return }
            self.imageView.image = image
        }
    }

    func setState(number: Int?, dimmed: Bool, tint: UIColor, onTint: UIColor) {
        if let number {
            badge.text = "\(number)"
            badge.backgroundColor = tint
            badge.textColor = onTint
        } else {
            badge.text = nil
            badge.backgroundColor = UIColor.black.withAlphaComponent(0.18)
        }
        dimView.isHidden = !dimmed
        accessibilityValue = number.map { Strings.libraryPickerSelected($0) }
        accessibilityTraits = number == nil ? .button : [.button, .selected]
    }
}
