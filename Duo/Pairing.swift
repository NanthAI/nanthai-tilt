import AVFoundation
import SwiftUI

struct Scanner: UIViewControllerRepresentable {
    var found: (String) -> Void
    var issue: (String) -> Void
    func makeUIViewController(context: Context) -> Camera {
        let camera = Camera()
        camera.found = found
        camera.issue = issue
        return camera
    }
    func updateUIViewController(_ controller: Camera, context: Context) {}
    static func dismantleUIViewController(_ controller: Camera, coordinator: ()) { controller.stop() }
}
final class Camera: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "tech.nanthai.tilt.camera")
    var found: ((String) -> Void)?
    var issue: ((String) -> Void)?
    var preview: AVCaptureVideoPreviewLayer?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var observation: NSKeyValueObservation?
    override func viewDidLoad() {
        super.viewDidLoad()
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.found != nil else { return }
                guard granted,
                    let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                        ?? AVCaptureDevice.default(for: .video),
                    let input = try? AVCaptureDeviceInput(device: camera), self.session.canAddInput(input)
                else {
                    self.issue?(L10n.text("Camera unavailable. Paste a pairing invitation instead."))
                    return
                }
                self.session.addInput(input)
                let output = AVCaptureMetadataOutput()
                guard self.session.canAddOutput(output) else {
                    self.issue?(L10n.text("QR reader unavailable."))
                    return
                }
                self.session.addOutput(output)
                guard output.availableMetadataObjectTypes.contains(.qr) else {
                    self.issue?(L10n.text("Paste your invitation instead."))
                    return
                }
                output.setMetadataObjectsDelegate(self, queue: .main)
                output.metadataObjectTypes = [.qr]
                let preview = AVCaptureVideoPreviewLayer(session: self.session)
                preview.videoGravity = .resizeAspectFill
                self.preview = preview
                preview.frame = self.view.bounds
                self.view.layer.addSublayer(preview)
                let rotation = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: preview)
                self.rotation = rotation
                self.observation = rotation.observe(
                    \.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]
                ) { [weak self] _, _ in
                    DispatchQueue.main.async { [weak self] in self?.rotatePreview() }
                }
                self.queue.async { [session = self.session] in session.startRunning() }
            }
        }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
        rotatePreview()
    }
    private func rotatePreview() {
        guard let angle = rotation?.videoRotationAngleForHorizonLevelPreview,
            let connection = preview?.connection, connection.isVideoRotationAngleSupported(angle),
            connection.videoRotationAngle != angle
        else { return }
        connection.videoRotationAngle = angle
    }
    func metadataOutput(
        _ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let code = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue,
            code.hasPrefix("tilt2:") || code.hasPrefix("tilt1:"), let found
        else { return }
        // The common scan/paste handler explains how to replace an old invitation.
        stop()
        found(code)
    }
    func stop() {
        found = nil
        issue = nil
        observation?.invalidate()
        observation = nil
        rotation = nil
        queue.async { [session] in session.stopRunning() }
    }
}
