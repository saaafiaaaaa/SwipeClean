import Foundation
import Photos
import UIKit

struct MediaItem: Identifiable, Hashable {
    let id: String
    let asset: PHAsset
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

final class PhotoKitService {
    static let shared = PhotoKitService()
    let imageManager = PHCachingImageManager()

    func authorization() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .notDetermined {
            return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        return current
    }

    func fetch() -> [MediaItem] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let results = PHAsset.fetchAssets(with: options)
        var items: [MediaItem] = []
        items.reserveCapacity(results.count)
        results.enumerateObjects { asset, _, _ in
            if asset.mediaType == .image || asset.mediaType == .video {
                items.append(MediaItem(id: asset.localIdentifier, asset: asset))
            }
        }
        return items
    }

    func thumbnail(_ asset: PHAsset, size: CGSize = CGSize(width: 1100, height: 1500)) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            var completed = false
            imageManager.requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !degraded && !completed {
                    completed = true
                    continuation.resume(returning: image)
                }
            }
        }
    }

    func delete(_ ids: [String]) async throws {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        guard assets.count > 0 else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets)
        }
    }
}
