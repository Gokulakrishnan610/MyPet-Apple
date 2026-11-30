import AppKit
import ScreenCaptureKit

@available(macOS 14, *)
@MainActor
final class CompanionWindowPicker: NSObject, SCContentSharingPickerObserver {
    private var completion: ((Result<SCContentFilter, Error>) -> Void)?

    func present(completion: @escaping (Result<SCContentFilter, Error>) -> Void) {
        self.completion = completion
        let picker = SCContentSharingPicker.shared
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow, .singleDisplay]
        picker.configuration = configuration
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    func cancel() {
        completion = nil
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
    }

    private func finish(_ result: Result<SCContentFilter, Error>) {
        let handler = completion
        cancel()
        handler?(result)
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.finish(.failure(NovaError("Window selection cancelled."))) }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in self.finish(.failure(error)) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard self.completion != nil else { return }
            self.finish(.success(filter))
        }
    }

    /// Captures one JPEG frame that fits inside a NovaLink reply.
    static func capture(_ filter: SCContentFilter) async throws -> Data {
        let configuration = SCStreamConfiguration()
        let size = filter.contentRect.size
        let scale = min(1, 1000 / max(1, size.width, size.height))
        configuration.width = max(1, Int(size.width * scale))
        configuration.height = max(1, Int(size.height * scale))
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let bitmap = NSBitmapImageRep(cgImage: image)
        for quality in [0.5, 0.38, 0.28, 0.2] {
            if let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: quality]),
               data.count <= 165_000 { return data }
        }
        throw NovaError("The frame is too large to share.")
    }
}
