import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

/// A QR code of `text`, sharp (nearest-neighbour), 240 pt scaled by the Flick Frame factor.
struct QRCode: View {
    var text: String
    var side: CGFloat = 240

    var body: some View {
        if let image = Self.image(text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none).resizable()
                .frame(width: side.ui, height: side.ui)
                .padding(12.ui)
                .background(.white, in: RoundedRectangle(cornerRadius: 16.ui, style: .continuous))
                .accessibilityLabel(L("QR code for plex.tv/link"))
        }
    }

    /// One pixel per module with a quiet zone; the view scales it up unsmoothed.
    static func image(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
