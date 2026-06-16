import SwiftUI

struct ExposureDialView: View {
    @Binding var value: Float
    
    // Config
    let minEV: Float = -2.0
    let maxEV: Float = 2.0
    let stepEV: Float = 1.0 / 3.0
    let tickSpacing: CGFloat = 30.0
    
    @State private var dragOffset: CGFloat = 0
    @State private var isDragging: Bool = false
    @State private var initialValueOnDrag: Float = 0
    
    @State private var feedbackGenerator = UISelectionFeedbackGenerator()
    
    var body: some View {
        VStack(spacing: 4) {
            // Top indicator
            Text("∇")
                .font(.system(size: 10))
                .foregroundColor(.black)
            
            // The Dial
            GeometryReader { proxy in
                let centerWidth = proxy.size.width / 2
                let totalSteps = Int(round((maxEV - minEV) / stepEV))
                
                // Display value determines layout offset
                let displayValue = isDragging ? (initialValueOnDrag - Float(dragOffset / tickSpacing) * stepEV) : value
                let currentStepIndex = (displayValue - minEV) / stepEV
                let baseOffset = centerWidth - CGFloat(currentStepIndex) * tickSpacing
                
                HStack(spacing: 0) {
                    ForEach(0...totalSteps, id: \.self) { i in
                        let ev = minEV + Float(i) * stepEV
                        let isWhole = abs(ev.truncatingRemainder(dividingBy: 1.0)) < 0.01
                        
                        ZStack {
                            if isWhole {
                                Text(String(format: "%.0f", ev))
                                    .font(.system(size: 14, weight: .regular, design: .monospaced))
                                    .foregroundColor(.black)
                            } else {
                                Circle()
                                    .fill(Color.black)
                                    .frame(width: 3, height: 3)
                            }
                        }
                        .frame(width: tickSpacing)
                    }
                }
                .offset(x: baseOffset - (tickSpacing / 2.0)) // shift by half tick to align center
            }
            .frame(height: 20)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !isDragging {
                            isDragging = true
                            initialValueOnDrag = value
                            feedbackGenerator.prepare()
                        }
                        
                        let translation = gesture.translation.width
                        dragOffset = translation
                        
                        let stepsShifted = -translation / tickSpacing
                        let tempValue = initialValueOnDrag + Float(stepsShifted) * stepEV
                        let clamped = min(max(tempValue, minEV), maxEV)
                        
                        // Provide haptic feedback if crossing a step
                        let currentStep = round(value / stepEV)
                        let newStep = round(clamped / stepEV)
                        if newStep != currentStep {
                            feedbackGenerator.selectionChanged()
                            feedbackGenerator.prepare()
                            // Also update real value live so the camera reacts!
                            value = min(max(newStep * stepEV, minEV), maxEV)
                        }
                    }
                    .onEnded { gesture in
                        let translation = gesture.translation.width
                        let stepsShifted = -translation / tickSpacing
                        let tempValue = initialValueOnDrag + Float(stepsShifted) * stepEV
                        let snappedSteps = round(tempValue / stepEV)
                        let snappedValue = min(max(snappedSteps * stepEV, minEV), maxEV)
                        
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            value = snappedValue
                            isDragging = false
                            dragOffset = 0
                        }
                    }
            )
            .mask(
                LinearGradient(
                    gradient: Gradient(colors: [.clear, .black, .black, .clear]),
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            
            // Bottom indicator
            Text("Δ")
                .font(.system(size: 10))
                .foregroundColor(.black)
        }
    }
}
