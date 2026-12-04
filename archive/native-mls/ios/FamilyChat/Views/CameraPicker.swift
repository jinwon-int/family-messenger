// 「사진 찍기」(#947, 오너 요청 2026-12-04): 작성창 「+」 메뉴에서 시스템 카메라로 한 장 찍어 바로 첨부로 보낸다.
// 찍은 사진은 사진 보관함에 저장하지 않는다(보관함 쓰기·읽기 권한 없음 — 카메라 권한 `NSCameraUsageDescription` 만).
import SwiftUI
import UIKit

struct CameraPicker: UIViewControllerRepresentable {
    /// 카메라가 없는 기기(시뮬레이터 등)에서는 메뉴 항목을 숨긴다.
    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    @Binding var isPresented: Bool
    /// 찍은 사진(취소하면 부르지 않는다).
    let onCapture: (UIImage) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = ["public.image"]
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let image = info[.originalImage] as? UIImage
            parent.isPresented = false
            if let image { parent.onCapture(image) }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.isPresented = false
        }
    }
}
