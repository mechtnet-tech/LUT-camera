import SwiftUI

enum CaptureMode: String, CaseIterable {
    case video
    case photo
}

struct ModeToggle: View {
    let mode: CaptureMode
    let onModeChange: (CaptureMode) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(CaptureMode.allCases, id: \.self) { item in
                Button {
                    onModeChange(item)
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 13, weight: .regular, design: .monospaced))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(
                            Group {
                                if mode == item {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(Color.white)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(Color.black, lineWidth: 1)
                                        )
                                }
                            }
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .frame(width: 180, height: 36)
    }
}
