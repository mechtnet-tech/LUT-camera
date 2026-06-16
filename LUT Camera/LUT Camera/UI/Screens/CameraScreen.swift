import SwiftUI
import PhotosUI
import OSLog

struct CameraScreen: View {
    @StateObject private var viewModel = CameraViewModel()
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var focusIndicatorPoint: CGPoint?
    @State private var zoomBaseValue: CGFloat = 1.0
    @State private var interactionTimerTask: Task<Void, Never>?
    @State private var touchStartTime: Date? = nil
    @State private var longPressWorkItem: Task<Void, Never>? = nil
    @GestureState private var isPinching: Bool = false

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            VStack(spacing: 0) {
                TopStatusBar(filterName: viewModel.currentLUTDisplayName)
                    .padding(.horizontal, 24)
                    .padding(.top, 10)

                previewSurface()
                    .padding(.top, 16)

                // Add the exposure dial here
                ExposureDialView(
                    value: Binding(
                        get: { viewModel.exposureValue },
                        set: { viewModel.setExposure($0) }
                    )
                )
                .padding(.bottom, 16)

                CaptureControls(
                    mode: viewModel.captureMode,
                    isRecording: viewModel.isRecording,
                    photoPickerSelection: $selectedPhotoItem,
                    galleryThumbnail: viewModel.galleryThumbnail,
                    availableZoomFactors: viewModel.availableZoomFactors,
                    currentZoomFactor: viewModel.currentZoomFactor,
                    onShutterTap: viewModel.shutterTapped,
                    onModeChange: { viewModel.setCaptureMode($0) },
                    onZoomTap: { viewModel.setZoom($0) }
                )
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
            }
        }
        .task {
            await viewModel.prepareCamera()
            AppLogger.camera.info("Camera screen appeared")
        }
        .onDisappear {
            viewModel.shutdownCamera()
            interactionTimerTask?.cancel()
        }
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    AppLogger.storage.info("Picked photo from library, bytes=\(data.count, privacy: .public)")
                }
            }
        }
        .onChange(of: viewModel.focusPoint) { _, newValue in
            if newValue == nil {
                withAnimation(.easeInOut(duration: 0.3)) {
                    focusIndicatorPoint = nil
                }
            }
        }
        .onChange(of: viewModel.currentZoomFactor) { _, newValue in
            if !isPinching {
                zoomBaseValue = newValue
            }
        }
    }

    private func resetInteractionTimer() {
        interactionTimerTask?.cancel()
        interactionTimerTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000) // 2 seconds
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.35)) {
                focusIndicatorPoint = nil
            }
        }
    }

    private func previewSurface() -> some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                CameraMetalPreviewView(renderer: viewModel.previewRenderer)

                if let focusIndicatorPoint {
                    FocusReticle()
                        .position(focusIndicatorPoint)
                }

                // Video Duration Timer Pill
                if viewModel.isRecording {
                    Text(viewModel.recordingDurationText)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.red)
                        .clipShape(Capsule())
                        .position(x: size.width / 2, y: 35)
                        .transition(.opacity)
                }

                // AE/AF Lock Banner
                if viewModel.isLockedAEAF {
                    Text("AE/AF LOCK")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.yellow)
                        .cornerRadius(4)
                        .position(x: size.width / 2, y: viewModel.isRecording ? 75 : 35)
                        .transition(.opacity)
                }

                Color.clear
                    .contentShape(Rectangle())
                    .gesture(previewDragGesture(size: size))
                    .simultaneousGesture(previewMagnificationGesture())
            }
        }
        .aspectRatio(viewModel.captureMode == .photo ? 3.0 / 4.0 : 9.0 / 16.0, contentMode: .fit)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: viewModel.captureMode)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .background(Color.black)
        .clipped()
    }

    private func previewDragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if touchStartTime == nil {
                    touchStartTime = Date()
                    let startPoint = value.startLocation
                    
                    longPressWorkItem?.cancel()
                    longPressWorkItem = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 600_000_000) // 0.6 seconds
                        guard !Task.isCancelled else { return }
                        
                        viewModel.lockAEAF(at: startPoint, in: size)
                        
                        let generator = UINotificationFeedbackGenerator()
                        generator.notificationOccurred(.success)
                        
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            focusIndicatorPoint = startPoint
                        }
                    }
                }
                
                let movement = hypot(value.translation.width, value.translation.height)
                if movement > 10 {
                    longPressWorkItem?.cancel()
                }
            }
            .onEnded { value in
                longPressWorkItem?.cancel()
                touchStartTime = nil
                
                let absX = abs(value.translation.width)
                let absY = abs(value.translation.height)
                let movement = hypot(value.translation.width, value.translation.height)

                if absX > 30, absX > absY {
                    value.translation.width < 0 ? viewModel.nextLUT() : viewModel.previousLUT()
                    AppLogger.ui.info("LUT swipe detected: \(value.translation.width, privacy: .public)")
                    withAnimation {
                        focusIndicatorPoint = nil
                    }
                } else if movement < 12 {
                    focusIndicatorPoint = value.location
                    viewModel.focus(at: viewModel.cameraPoint(from: value.location, in: size))
                    resetInteractionTimer()
                } else {
                    if !viewModel.isLockedAEAF {
                        resetInteractionTimer()
                    }
                }
            }
    }

    private func previewMagnificationGesture() -> some Gesture {
        MagnificationGesture()
            .updating($isPinching) { _, state, _ in
                state = true
            }
            .onChanged { scale in
                let minZoom = viewModel.availableZoomFactors.first ?? 1.0
                let maxZoom = viewModel.maxZoomFactor
                let nextZoom = max(minZoom, min(maxZoom, zoomBaseValue * scale))
                viewModel.setZoom(nextZoom)
            }
            .onEnded { _ in
                zoomBaseValue = viewModel.currentZoomFactor
            }
    }
}
