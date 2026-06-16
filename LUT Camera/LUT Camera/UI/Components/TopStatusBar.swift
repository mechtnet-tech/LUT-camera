import SwiftUI

struct TopStatusBar: View {
    let filterName: String

    var body: some View {
        HStack {
            Text(filterName)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(.black)
            
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
