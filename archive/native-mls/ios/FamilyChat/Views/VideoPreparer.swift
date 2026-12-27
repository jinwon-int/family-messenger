// 동영상 보내기 준비(#1263, 오너 요청 2026-12-27 「아이폰 한데앱에서 동영상 보낼 수 있게」). iPhone 동영상은 대개 HEVC `.mov` 라 웹·안드로이드에서
// 안 열릴 수 있고, 몇 초만 찍어도 크다. 그래서 보내기 전에 언제나 H.264 `.mp4` 로 바꾼다.
//   · 크기: 720p 부터 만들어 보고, 첨부 한도(50 MiB)를 넘으면 화질을 한 단계씩 낮춘다. 끝까지 넘으면 보내지 않고 알린다 — 몰래 자르지 않는다
//     (`fileLengthLimit` 은 한도에서 뒤를 잘라 낼 수 있어 쓰지 않는다).
//   · 위치 등 개인 정보 표식은 뺀다(`AVMetadataItemFilter.forSharing`).
//   · 변환은 이 기기 안에서만 하고, 임시 파일은 끝나면 지운다.
import AVFoundation
import CoreTransferable
import Foundation
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import FamilyMLSCore

enum VideoPreparer {
    enum Outcome: Equatable {
        /// 보낼 mp4(한도 안).
        case ready(Data)
        /// 가장 낮은 화질로도 한도를 넘는다.
        case tooLong
        /// 읽거나 바꾸지 못했다(손상 · iCloud 에서 받지 못함 · 도중에 앱을 떠남).
        case failed
    }

    /// 화질 단계(높은 것부터). 원본이 더 작으면 키우지 않는다. 모두 H.264 + AAC.
    static let presets = [AVAssetExportPreset1280x720, AVAssetExportPreset960x540, AVAssetExportPreset640x480,
                          AVAssetExportPresetMediumQuality, AVAssetExportPresetLowQuality]

    static func prepare(_ asset: AVAsset, limit: Int = AttachmentPreparer.limit) async -> Outcome {
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else { return .failed }
        var tooLong = false
        for preset in presets {
            switch await export(asset, preset: preset, limit: limit) {
            case .ready(let data): return .ready(data)
            case .tooLong: tooLong = true
            case .failed: break   // 이 단계를 못 쓰는 원본일 수 있다 — 다음 단계로
            }
        }
        return tooLong ? .tooLong : .failed
    }

    /// 예상 크기가 한도의 두 배를 넘는 단계는 만들어 보지 않는다(긴 동영상을 단계마다 끝까지 바꾸지 않게). 예상은 어림이라 넉넉히 두고,
    /// 보낼지는 만든 파일의 실제 크기로 정한다.
    static func worthTrying(estimate: Int64, limit: Int) -> Bool { estimate <= Int64(limit) * 2 }

    private static func export(_ asset: AVAsset, preset: String, limit: Int) async -> Outcome {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset), session.supportedFileTypes.contains(.mp4) else { return .failed }
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        session.metadataItemFilter = .forSharing()
        guard worthTrying(estimate: await estimatedBytes(session), limit: limit) else { return .tooLong }
        let url = temporaryURL(pathExtension: "mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        session.outputURL = url
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { done.resume() }
        }
        guard session.status == .completed,
              let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes > 0 else { return .failed }
        guard bytes <= limit else { return .tooLong }
        guard let data = try? Data(contentsOf: url) else { return .failed }
        return .ready(data)
    }

    /// 모르면 0(그러면 만들어 본다).
    private static func estimatedBytes(_ session: AVAssetExportSession) async -> Int64 {
        await withCheckedContinuation { (done: CheckedContinuation<Int64, Never>) in
            session.estimateOutputFileLength { bytes, error in done.resume(returning: error == nil ? bytes : 0) }
        }
    }

    static func temporaryURL(pathExtension: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("hande-video-\(UUID().uuidString)").appendingPathExtension(pathExtension)
    }

    // MARK: 고른 것 → 동영상

    /// 보관함 선택 창에서 고른 것. 사진이면 nil(사진 경로로 보낸다). iCloud 에만 있으면 받는다. 느린 동작 · 편집한 동영상은 보이는 그대로다.
    static func prepare(picked asset: PHAsset) async -> Outcome? {
        guard asset.mediaType == .video else { return nil }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.version = .current
        let movie = await withCheckedContinuation { (done: CheckedContinuation<AVAsset?, Never>) in
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { movie, _, _ in done.resume(returning: movie) }
        }
        guard let movie else { return .failed }
        return await prepare(movie)
    }

    /// 시스템 선택 창에서 고른 것. 사진(Live Photo 포함)이면 nil.
    static func prepare(picked item: PhotosPickerItem) async -> Outcome? {
        guard isVideo(item.supportedContentTypes) else { return nil }
        guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else { return .failed }
        defer { try? FileManager.default.removeItem(at: movie.url) }
        return await prepare(AVURLAsset(url: movie.url))
    }

    static func isVideo(_ types: [UTType]) -> Bool {
        types.contains { $0.conforms(to: .movie) } && !types.contains { $0.conforms(to: .image) }
    }
}

/// 시스템 선택 창이 넘기는 동영상 파일. 받은 파일은 콜백이 끝나면 사라지므로 임시 폴더로 옮겨 둔다(메모리에 올리지 않는다).
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let source = received.file.pathExtension
            let copy = VideoPreparer.temporaryURL(pathExtension: source.isEmpty ? "mov" : source)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedMovie(url: copy)
        }
    }
}
