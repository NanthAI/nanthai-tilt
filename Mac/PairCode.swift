import CoreImage.CIFilterBuiltins
import Foundation

enum PairCode {
    static func qr(_ code: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(code.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 5, y: 5)) else {
            return nil
        }
        return CIContext().createCGImage(output, from: output.extent)
    }
}
