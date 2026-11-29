import SwiftUI
import PhotosUI
import UIKit
import CrusadersKit

/// Shrinks photos to a small JPEG before they're saved, so they fit inside the app's iCloud records
/// (see `PictureLimits`).
enum PictureProcessing {
    /// The photo as a JPEG no bigger than `PictureLimits.maxPixelSize` on its longest side and
    /// `PictureLimits.maxBytes` in size. Nil if it can't be made that small.
    static func prepare(_ image: UIImage, maxBytes: Int = PictureLimits.maxBytes) -> Data? {
        var side = PictureLimits.maxPixelSize
        while side >= 96 {
            let resized = resize(image, maxSide: side)
            for quality in [0.8, 0.65, 0.5, 0.35] {
                if let data = resized.jpegData(compressionQuality: quality), data.count <= maxBytes {
                    return data
                }
            }
            side = side * 3 / 4
        }
        return nil
    }

    /// Reads picked photo data (HEIC, PNG, JPEG…) and shrinks it.
    static func prepare(data: Data) -> Data? {
        UIImage(data: data).flatMap { prepare($0) }
    }

    static func resize(_ image: UIImage, maxSide: Int) -> UIImage {
        // Pixel size, so a 3x screenshot isn't kept 3 times too big.
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let fitted = PictureLimits.fittedSize(width: pixelWidth, height: pixelHeight, maxSide: maxSide)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: fitted.width, height: fitted.height)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            // JPEG has no transparency: put see-through PNGs on parchment rather than black.
            UIColor(ThemePalette.parchment).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// A saved picture, or an icon when there is none.
struct PictureThumbnail: View {
    let picture: Data?
    let systemImage: String
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let picture, let image = UIImage(data: picture) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.45))
                    .foregroundStyle(Theme.inkSoft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.card)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18))
        .overlay(RoundedRectangle(cornerRadius: size * 0.18).stroke(Theme.rule, lineWidth: 1))
        .accessibilityHidden(picture == nil)
        .accessibilityLabel("Picture")
    }
}

/// A big picture at the top of a detail screen. Shows nothing when there's no picture.
struct PictureBanner: View {
    let picture: Data?
    var identifier = "picture.banner"

    var body: some View {
        if let picture, let image = UIImage(data: picture) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                .accessibilityLabel("Picture")
                .accessibilityIdentifier(identifier)
        }
    }
}

/// Form rows for adding a picture from Photos or the camera, and removing it.
/// Put it inside a `ThemedSection`.
struct PictureField: View {
    @Binding var picture: Data?
    let systemImage: String
    /// Start of the accessibility identifiers, e.g. "itemEditor" gives "itemEditor.picture.choose".
    let identifier: String

    @State private var pickedItem: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var problem: String?
    @State private var isWorking = false

    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    var body: some View {
        HStack(spacing: 12) {
            PictureThumbnail(picture: picture, systemImage: systemImage, size: 72)
            Text(picture == nil ? "No picture yet" : "Picture added")
                .font(.serif(.body))
                .foregroundStyle(Theme.inkSoft)
                .accessibilityIdentifier("\(identifier).picture.status")
            if isWorking { ProgressView() }
        }

        PhotosPicker(selection: $pickedItem, matching: .images, photoLibrary: .shared()) {
            Label(picture == nil ? "Choose from Photos" : "Choose a different photo", systemImage: "photo.on.rectangle")
        }
        .accessibilityIdentifier("\(identifier).picture.choose")
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            load(item)
        }
        .fullScreenCover(isPresented: $showingCamera) {
            CameraPicker { image in
                use(PictureProcessing.prepare(image))
            }
            .ignoresSafeArea()
        }

        if cameraAvailable {
            Button("Take a photo", systemImage: "camera") { showingCamera = true }
                .accessibilityIdentifier("\(identifier).picture.camera")
        }

        if picture != nil {
            Button("Remove picture", systemImage: "trash", role: .destructive) {
                picture = nil
                problem = nil
            }
            .accessibilityIdentifier("\(identifier).picture.remove")
        }

        if let problem {
            Text(problem)
                .foregroundStyle(Theme.crimson)
                .accessibilityIdentifier("\(identifier).picture.problem")
        }
    }

    private func load(_ item: PhotosPickerItem) {
        isWorking = true
        Task {
            defer {
                isWorking = false
                pickedItem = nil
            }
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                problem = "That photo couldn't be opened. Try another one."
                return
            }
            let prepared = await Task.detached(priority: .userInitiated) { PictureProcessing.prepare(data: data) }.value
            use(prepared)
        }
    }

    private func use(_ prepared: Data?) {
        if let prepared {
            picture = prepared
            problem = nil
        } else {
            problem = "That photo couldn't be used. Try another one."
        }
    }
}

/// The system camera, for taking a new photo.
struct CameraPicker: UIViewControllerRepresentable {
    let onPick: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                parent.onPick(image)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
