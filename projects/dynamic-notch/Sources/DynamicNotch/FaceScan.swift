import AVFoundation
import Vision

final class FaceScan: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "DynamicNotch.camera", qos: .userInitiated)
    private let request = VNDetectFaceRectanglesRequest()
    private var session: AVCaptureSession?
    private var completion: ((String) -> Void)?
    private var lastFrame: TimeInterval = 0

    func scan(completion: @escaping (String) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            guard allowed else {
                completion("Consenti la fotocamera in Impostazioni di Sistema.")
                return
            }
            self.queue.async {
                self.start(completion: completion)
            }
        }
    }

    private func start(completion: @escaping (String) -> Void) {
        guard session == nil,
              let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera) else {
            completion("Fotocamera non disponibile.")
            return
        }
        let session = AVCaptureSession()
        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddInput(input), session.canAddOutput(output) else {
            completion("Impossibile avviare la fotocamera.")
            return
        }
        session.addInput(input)
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        self.session = session
        self.completion = completion
        lastFrame = 0
        session.startRunning()
        queue.asyncAfter(deadline: .now() + 3) { [weak self, weak session] in
            guard let self, let session, self.session === session else { return }
            self.finish("Nessun volto rilevato.")
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard session != nil, now - lastFrame >= 0.2,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now
        do {
            try VNImageRequestHandler(cvPixelBuffer: pixels).perform([request])
            if request.results?.isEmpty == false {
                finish("Volto rilevato. Fotocamera spenta.")
            }
        } catch {
            finish("Scansione interrotta.")
        }
    }

    private func finish(_ message: String) {
        let callback = completion
        completion = nil
        session?.stopRunning()
        session = nil
        callback?(message)
    }
}
