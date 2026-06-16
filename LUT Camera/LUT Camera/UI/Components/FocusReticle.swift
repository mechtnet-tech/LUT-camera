import SwiftUI

struct FocusReticle: View {
    @State private var scale: CGFloat = 1.5

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .stroke(Color.yellow, lineWidth: 1.2)
                .frame(width: 64, height: 64)
        }
        .scaleEffect(scale)
        .onAppear {
            withAnimation(.easeOut(duration: 0.2)) {
                scale = 1.0
            }
        }
    }
}
