import SwiftUI
import UIKit

struct FrameOverlayView: View {
    let resourceName: String

    var body: some View {
        if let uiImage = UIImage(named: resourceName) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .allowsHitTesting(false)
        }
    }
}
