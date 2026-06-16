import SwiftUI
import PhotosUI

struct CaptureControls: View {
    let mode: CaptureMode
    let isRecording: Bool
    let photoPickerSelection: Binding<PhotosPickerItem?>
    let galleryThumbnail: UIImage?
    let availableZoomFactors: [CGFloat]
    let currentZoomFactor: CGFloat
    let onShutterTap: () -> Void
    let onModeChange: (CaptureMode) -> Void
    let onZoomTap: (CGFloat) -> Void

    var body: some View {
        VStack(spacing: 20) {
            // Row 1: Mode Selection Toggle (now placed above shutter)
            ModeToggle(mode: mode, onModeChange: onModeChange)

            // Row 2: Controls HStack (Shutter, Gallery, and Spacer)
            HStack {
                // Gallery button on the left with preview thumbnail
                PhotosPicker(selection: photoPickerSelection, matching: .any(of: [.images, .videos])) {
                    Group {
                        if let thumbnail = galleryThumbnail {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.black.opacity(0.15), lineWidth: 1)
                                )
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.black, lineWidth: 1)
                                .frame(width: 56, height: 56)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.white.opacity(0.35))
                                )
                        }
                    }
                }

                Spacer(minLength: 0)

                // Shutter Button in the center
                Button(action: onShutterTap) {
                    ZStack {
                        Circle()
                            .stroke(Color.black, lineWidth: 3)
                            .frame(width: 72, height: 72)
                        
                        if mode == .video {
                            if isRecording {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.red)
                                    .frame(width: 30, height: 30)
                            } else {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 58, height: 58)
                            }
                        } else {
                            Circle()
                                .fill(Color.black)
                                .frame(width: 58, height: 58)
                        }
                    }
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isRecording)
                    .animation(.spring(response: 0.3, dampingFraction: 0.7), value: mode)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                // Zoom controls on the right
                HStack(spacing: 8) {
                    ForEach(availableZoomFactors, id: \.self) { factor in
                        Button {
                            onZoomTap(factor)
                        } label: {
                            Text(formatZoomFactor(factor))
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(abs(currentZoomFactor - factor) < 0.1 ? .yellow : .black)
                                .frame(width: 34, height: 34)
                                .background(
                                    Circle()
                                        .fill(Color.black.opacity(abs(currentZoomFactor - factor) < 0.1 ? 0.8 : 0.35))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(width: 100, height: 56, alignment: .trailing)
            }
        }
    }
    
    private func formatZoomFactor(_ factor: CGFloat) -> String {
        let isInteger = factor.truncatingRemainder(dividingBy: 1.0) == 0
        return isInteger ? String(format: "%.0fx", factor) : String(format: "%.1fx", factor)
    }
}
