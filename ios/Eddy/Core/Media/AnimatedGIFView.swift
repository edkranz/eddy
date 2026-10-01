import SwiftUI
import UIKit

struct AnimatedGIFView: UIViewRepresentable {
    let gif: DecodedGIF

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.contentMode = .scaleAspectFit
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.animationImages = gif.frames
        view.animationDuration = gif.duration
        view.startAnimating()
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {}
}
