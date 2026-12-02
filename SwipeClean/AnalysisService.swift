import Foundation
import Photos
import UIKit
import CryptoKit

struct AnalysisResult {
    var sizes: [String: Int64] = [:]
    var duplicates: Set<String> = []
    var similar: Set<String> = []
    var blurry: Set<String> = []
}

actor AnalysisService {
    static let shared = AnalysisService()

    func analyze(_ items: [MediaItem], progress: @escaping @Sendable (Double) -> Void) async -> AnalysisResult {
        var result = AnalysisResult()
        var visualGroups: [UInt64: [String]] = [:]
        for (index, item) in items.enumerated() {
            let resources = PHAssetResource.assetResources(for: item.asset)
            result.sizes[item.id] = resources.reduce(0) { partial, resource in
                let value = resource.value(forKey: "fileSize") as? Int64 ?? 0
                return partial + max(0, value)
            }
            if item.asset.mediaType == .image,
               let image = await PhotoKitService.shared.thumbnail(item.asset, size: CGSize(width: 128, height: 128)),
               let hash = perceptualHash(image) {
                visualGroups[hash, default: []].append(item.id)
                if blurScore(image) < 70 { result.blurry.insert(item.id) }
            }
            if index % 50 == 0 { progress(Double(index + 1) / Double(max(1, items.count))) }
        }
        // Same visual hash is a candidate for near-duplicate, not proof of byte-identical originals.
        for ids in visualGroups.values where ids.count > 1 { result.similar.formUnion(ids) }
        // Compare original resource bytes for exact duplicates in groups of visually identical assets.
        var hashes: [String: [String]] = [:]
        for ids in visualGroups.values where ids.count > 1 {
            for id in ids {
                guard let item = items.first(where: { $0.id == id }),
                      let digest = await exactDigest(item.asset) else { continue }
                hashes[digest, default: []].append(id)
            }
        }
        for ids in hashes.values where ids.count > 1 { result.duplicates.formUnion(ids) }
        progress(1)
        return result
    }

    private func exactDigest(_ asset: PHAsset) async -> String? {
        guard let resource = PHAssetResource.assetResources(for: asset).first else { return nil }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false // avoid massive downloads without explicit consent
        return await withCheckedContinuation { continuation in
            var hasher = SHA256()
            PHAssetResourceManager.default().requestData(for: resource, options: options, dataReceivedHandler: { data in
                hasher.update(data: data)
            }, completionHandler: { error in
                continuation.resume(returning: error == nil ? hasher.finalize().map { String(format: "%02x", $0) }.joined() : nil)
            })
        }
    }

    private func grayPixels(_ image: UIImage, dimension: Int) -> [UInt8]? {
        guard let cg = image.cgImage else { return nil }
        var pixels = [UInt8](repeating: 0, count: dimension * dimension)
        guard let ctx = CGContext(data: &pixels, width: dimension, height: dimension,
                                  bitsPerComponent: 8, bytesPerRow: dimension,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: dimension, height: dimension))
        return pixels
    }
    private func perceptualHash(_ image: UIImage) -> UInt64? {
        guard let p = grayPixels(image, dimension: 8) else { return nil }
        let mean = p.reduce(0) { $0 + Int($1) } / p.count
        return p.enumerated().reduce(UInt64(0)) { acc, pair in
            acc | (pair.element >= mean ? (UInt64(1) << UInt64(pair.offset)) : 0)
        }
    }
    private func blurScore(_ image: UIImage) -> Double {
        guard let p = grayPixels(image, dimension: 32) else { return .infinity }
        var sum = 0.0
        for y in 1..<31 { for x in 1..<31 {
            let i = y * 32 + x
            let lap = 4 * Int(p[i]) - Int(p[i-1]) - Int(p[i+1]) - Int(p[i-32]) - Int(p[i+32])
            sum += Double(lap * lap)
        }}
        return sum / 900
    }
}
