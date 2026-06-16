import SwiftUI
import MetalKit
import UIKit

struct CameraMetalPreviewView: UIViewRepresentable {
    let renderer: CameraRenderer

    func makeUIView(context: Context) -> MTKView {
        let device = MTLCreateSystemDefaultDevice()
        let view = MTKView(frame: .zero, device: device)
        view.delegate = renderer
        view.framebufferOnly = false
        view.enableSetNeedsDisplay = false
        view.isPaused = false
        view.preferredFramesPerSecond = 60
        view.colorPixelFormat = .bgra8Unorm
        view.contentMode = .scaleAspectFill
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        if uiView.delegate == nil {
            uiView.delegate = renderer
        }
    }
}
