import SwiftUI
import PhotosUI
import UIKit

struct SavedPhoto: Identifiable, Hashable {
    let id: URL
    var url: URL { id }
}

struct ContentView: View {
    @State private var savedPhotos: [SavedPhoto] = []
    @State private var selectedItems: [PhotosPickerItem] = []
    @State private var fullScreenPhoto: SavedPhoto?
    @State private var isImporting = false

    private let columns = [
        GridItem(.adaptive(minimum: 100), spacing: 4)
    ]

    private var vaultDirectoryURL: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = documents.appendingPathComponent("VaultPhotos", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder
    }

    var body: some View {
        NavigationView {
            Group {
                if savedPhotos.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 48))
                            .foregroundColor(.secondary)
                        Text("尚未儲存任何照片")
                            .font(.headline)
                        Text("點擊右上角「＋」從相簿複製照片到保險庫，原圖刪除也不受影響。")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 4) {
                            ForEach(savedPhotos) { photo in
                                Button {
                                    fullScreenPhoto = photo
                                } label: {
                                    if let uiImage = UIImage(contentsOfFile: photo.url.path) {
                                        Image(uiImage: uiImage)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(minWidth: 100, minHeight: 100)
                                            .aspectRatio(1, contentMode: .fill)
                                            .clipped()
                                    } else {
                                        Color.gray.opacity(0.2)
                                            .aspectRatio(1, contentMode: .fill)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(4)
                    }
                }
            }
            .navigationTitle("KunPhotoVault")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    PhotosPicker(
                        selection: $selectedItems,
                        maxSelectionCount: 10,
                        matching: .images
                    ) {
                        if isImporting {
                            ProgressView()
                        } else {
                            Image(systemName: "plus")
                        }
                    }
                    .disabled(isImporting)
                }
            }
            .onChange(of: selectedItems) { newItems in
                guard !newItems.isEmpty else { return }
                Task {
                    await importPhotos(newItems)
                }
            }
            .fullScreenCover(item: $fullScreenPhoto) { photo in
                FullScreenPhotoView(photoURL: photo.url) {
                    fullScreenPhoto = nil
                }
            }
            .onAppear {
                loadSavedPhotos()
            }
        }
        .navigationViewStyle(.stack)
    }

    private func loadSavedPhotos() {
        let fm = FileManager.default
        let folder = vaultDirectoryURL
        guard let urls = try? fm.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            savedPhotos = []
            return
        }

        let jpegURLs = urls.filter { url in
            let ext = url.pathExtension.lowercased()
            return ext == "jpg" || ext == "jpeg"
        }

        let sorted = jpegURLs.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return lDate > rDate
        }

        savedPhotos = sorted.map { SavedPhoto(id: $0) }
    }

    @MainActor
    private func importPhotos(_ items: [PhotosPickerItem]) async {
        isImporting = true
        defer {
            selectedItems = []
            isImporting = false
            loadSavedPhotos()
        }

        let folder = vaultDirectoryURL
        for item in items {
            guard let rawData = try? await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: rawData),
                  let jpegData = image.jpegData(compressionQuality: 0.9) else {
                continue
            }
            let fileURL = folder.appendingPathComponent("\(UUID().uuidString).jpg")
            try? jpegData.write(to: fileURL, options: [.atomic])
        }
    }
}

struct FullScreenPhotoView: View {
    let photoURL: URL
    let onDismiss: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            if let uiImage = UIImage(contentsOfFile: photoURL.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(.white.opacity(0.9))
                    .padding()
            }
        }
    }
}
