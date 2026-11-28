import AVFoundation
import Vision

enum FaceStatus: Equatable {
    case scanning, detected, noFace, permissionDenied, unavailable, interrupted
}

final class FaceScan: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "DynamicNotch.camera", qos: .userInitiated)
    private let request = VNDetectFaceRectanglesRequest()
    private var session: AVCaptureSession?
    private var completion: ((FaceStatus) -> Void)?
    private var lastFrame: TimeInterval = 0
    private var centeredFrames = 0

    func scan(completion: @escaping (FaceStatus) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            guard allowed else {
                completion(.permissionDenied)
                return
            }
            self.queue.async {
                self.start(completion: completion)
            }
        }
    }

    private func start(completion: @escaping (FaceStatus) -> Void) {
        guard session == nil,
              let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera) else {
            completion(.unavailable)
            return
        }
        let session = AVCaptureSession()
        if session.canSetSessionPreset(.vga640x480) {
            session.sessionPreset = .vga640x480
        }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddInput(input), session.canAddOutput(output) else {
            completion(.unavailable)
            return
        }
        session.addInput(input)
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        self.session = session
        self.completion = completion
        lastFrame = 0
        centeredFrames = 0
        session.startRunning()
        queue.asyncAfter(deadline: .now() + 3) { [weak self, weak session] in
            guard let self, let session, self.session === session else { return }
            self.finish(.noFace)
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
            let faces = request.results ?? []
            let centeredFace = faces.count == 1 && faces.contains { face in
                let bounds = face.boundingBox
                return abs(bounds.midX - 0.5) <= 0.23
                    && abs(bounds.midY - 0.5) <= 0.25
                    && bounds.width >= 0.15
            }
            centeredFrames = centeredFace ? centeredFrames + 1 : 0
            if centeredFrames >= 3 { finish(.detected) }
        } catch {
            finish(.interrupted)
        }
    }

    private func finish(_ status: FaceStatus) {
        let callback = completion
        completion = nil
        session?.stopRunning()
        session = nil
        callback?(status)
    }
}
