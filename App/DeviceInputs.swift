import Combine
import CoreLocation
import CoreTransferable
import ElephantCore
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

struct PickerPhoto: Transferable, Sendable {
    let jpeg: Data
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            // The system's temporary URL is used only inside this import closure.
            let url = file.file
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard (1...40 * 1024 * 1024).contains(size),
                  let image = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  (1...20_000).contains(width), (1...20_000).contains(height),
                  width * height <= 100_000_000,
                  let thumb = CGImageSourceCreateThumbnailAtIndex(image, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1600
                  ] as CFDictionary) else { throw PostFailure.invalidInput }

            // Create a new JPEG from pixels, without copying any source metadata.
            for quality in [0.86, 0.72, 0.56, 0.40] {
                let output = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
                else { continue }
                CGImageDestinationAddImage(destination, thumb,
                    [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                if CGImageDestinationFinalize(destination), MediaLimit.isJPEG(output as Data) {
                    return PickerPhoto(jpeg: output as Data)
                }
            }
            throw PostFailure.invalidInput
        }
    }

    static func display(_ data: Data) -> UIImage? {
        guard MediaLimit.isJPEG(data), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source), (type as String) == UTType.jpeg.identifier,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              (1...1600).contains(width), (1...1600).contains(height) else { return nil }
        return UIImage(data: data)
    }
}

final class AreaSuggestion: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var suggested: Area?
    @Published private(set) var message: String?
    @Published private(set) var pending = false
    private let manager = CLLocationManager()
    private var timeout: DispatchWorkItem?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func request() {
        guard !pending else { return }
        suggested = nil; message = nil; pending = true
        updateAuthorization()
    }

    func cancel() {
        timeout?.cancel(); timeout = nil
        pending = false
        manager.stopUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if pending, manager.authorizationStatus != .notDetermined { updateAuthorization() }
    }

    private func updateAuthorization() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            timeout?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.fail() }
            timeout = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
            manager.requestLocation()
        default: fail()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard pending, let position = locations.last,
              abs(position.timestamp.timeIntervalSinceNow) < 60,
              (0...5000).contains(position.horizontalAccuracy) else { fail(); return }
        // Coarsen on device; neither raw nor rounded coordinates are persisted or sent.
        let coarse = CLLocation(latitude: (position.coordinate.latitude * 100).rounded() / 100,
                                longitude: (position.coordinate.longitude * 100).rounded() / 100)
        let sillim = coarse.distance(from: CLLocation(latitude: 37.484, longitude: 126.929))
        let bongcheon = coarse.distance(from: CLLocation(latitude: 37.482, longitude: 126.942))
        guard min(sillim, bongcheon) < 3000, abs(sillim - bongcheon) > 200 else { fail(); return }
        cancel()
        suggested = sillim < bongcheon ? .sillim : .bongcheon
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { fail() }

    private func fail() {
        guard pending else { return }
        cancel()
        message = "동네를 추천하지 못했어요. 목록에서 직접 골라 주세요."
    }
}
