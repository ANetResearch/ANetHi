import HiCore
import HiDesign
import PhotosUI
import SwiftUI
import UIKit

/// UX v3 §5.4：`+` 菜单触发的系统选择器。`NoteSession.attach(_:)` 把选择器请求放进 `pickerRequest`，这里呈现：
/// 照片 / 截图 = `PHPicker`（不需要权限）；相机 = 系统相机（权限由 `PermissionCoordinator` 先在页内说明）。选中的图片变成待发送附件。
struct AttachPickers: ViewModifier {
    let session: NoteSession
    @State private var showPhotos = false
    @State private var screenshotsOnly = false
    @State private var items: [PhotosPickerItem] = []
    @State private var showCamera = false

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $showPhotos, selection: $items,
                          maxSelectionCount: max(1, NoteStore.maxAttachments - session.attachments.count),
                          matching: screenshotsOnly ? .screenshots : .images)
            .fullScreenCover(isPresented: $showCamera) {
                ComposerCameraPicker { url in
                    if let url { session.addPickedImage(url, title: V3.composer("attach.camera")) }
                }
                .ignoresSafeArea()
            }
            .onChange(of: session.pickerRequest) { _, req in
                guard let req else { return }
                switch req {
                case .photos: screenshotsOnly = false; showPhotos = true
                case .screenshots: screenshotsOnly = true; showPhotos = true
                case .camera: showCamera = true
                }
                session.pickerHandled()
            }
            .onChange(of: items) { _, picked in
                guard !picked.isEmpty else { return }
                let shots = screenshotsOnly
                items = []
                Task { await load(picked, screenshots: shots) }
            }
    }

    private func load(_ picked: [PhotosPickerItem], screenshots: Bool) async {
        for item in picked {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("pick-\(UUID().uuidString.prefix(8)).\(ext)")
            guard (try? data.write(to: url)) != nil else { continue }
            session.addAttachment(.init(title: V3.composer(screenshots ? "attach.shot" : "attach.photo"),
                                        icon: screenshots ? .scan : .image, value: .image(url)))
        }
    }
}

extension View {
    func attachPickers(_ session: NoteSession) -> some View { modifier(AttachPickers(session: session)) }
}

/// 系统相机（`UIImagePickerController`）。
struct ComposerCameraPicker: UIViewControllerRepresentable {
    let onResult: (URL?) -> Void
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(onResult: onResult) }

    final class Coord: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onResult: (URL?) -> Void
        init(onResult: @escaping (URL?) -> Void) { self.onResult = onResult }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            var url: URL?
            if let img = info[.originalImage] as? UIImage, let d = img.jpegData(compressionQuality: 0.9) {
                let u = FileManager.default.temporaryDirectory.appendingPathComponent("cam-\(UUID().uuidString.prefix(8)).jpg")
                if (try? d.write(to: u)) != nil { url = u }
            }
            picker.dismiss(animated: true) { self.onResult(url) }
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { picker.dismiss(animated: true) { self.onResult(nil) } }
    }
}
