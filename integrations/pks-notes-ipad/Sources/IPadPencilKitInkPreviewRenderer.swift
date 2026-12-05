import Foundation
import LeafspanShared
import PencilKit
import UIKit

struct IPadPencilKitInkPreviewRenderer: LeafspanInkPreviewRendering, Sendable {
    enum Failure: LocalizedError {
        case unsupportedPayload
        case renderingFailed

        var errorDescription: String? {
            switch self {
            case .unsupportedPayload:
                "The Ink payload format is not supported on this device."
            case .renderingFailed:
                "The Ink preview could not be rendered."
            }
        }
    }

    func render(
        payload: Data,
        format: LeafspanInkPayloadFormat,
        page: LeafspanInkPageDescriptor,
        output: LeafspanInkPreviewFormat
    ) async throws -> Data {
        guard format == .pencilKitDrawingV1 else {
            throw Failure.unsupportedPayload
        }

        return try await MainActor.run {
            let drawing: PKDrawing
            if payload.isEmpty {
                drawing = PKDrawing()
            } else {
                drawing = try PKDrawing(data: payload)
            }

            let canvas = page.coordinateSpace.canvasSize
            let bounds = CGRect(
                x: 0,
                y: 0,
                width: canvas.width,
                height: canvas.height
            )

            switch output {
            case .png:
                let image = drawing.image(from: bounds, scale: 2)
                guard let data = image.pngData() else {
                    throw Failure.renderingFailed
                }
                return data

            case .pdf:
                let renderer = UIGraphicsPDFRenderer(bounds: bounds)
                return renderer.pdfData { context in
                    context.beginPage()
                    let image = drawing.image(from: bounds, scale: 1)
                    image.draw(in: bounds)
                }
            }
        }
    }
}
