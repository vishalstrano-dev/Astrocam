import AVFoundation
import Photos
import SwiftUI
import Combine

class CameraManager: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private var currentDevice: AVCaptureDevice?
    private let sessionQueue = DispatchQueue(label: "camera.session.queue")

    // Exposure & Focus state
    @Published var isAutoExposure = true
    @Published var shutterSpeed: Double = 1.0 / 60.0 // seconds
    @Published var minShutter: Double = 1.0 / 4000.0
    @Published var maxShutter: Double = 1.0

    @Published var iso: Float = 100
    @Published var minISO: Float = 32
    @Published var maxISO: Float = 3200

    @Published var isManualFocus = false
    @Published var isInfinityZoom = false
    @Published var lensPosition: Float = 1.0

    // Capture settings
    @Published var isRAWEnabled = true
    @Published var timerSeconds: Int = 0 // 0, 3, or 5
    @Published var countdownRemaining: Int = 0
    @Published var activeLens: String = "1x"
    @Published var lastThumbnail: UIImage?

    private var timer: Timer?

    override init() {
        super.init()
        configureSession(lens: .builtInWideAngleCamera)
    }

    func configureSession(lens: AVCaptureDevice.DeviceType) {
        sessionQueue.async {
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo

            // Remove existing inputs
            self.session.inputs.forEach { self.session.removeInput($0) }

            guard let device = AVCaptureDevice.default(lens, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                return
            }

            self.session.addInput(input)
            self.currentDevice = device

            if self.session.outputs.isEmpty, self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
                self.photoOutput.isHighResolutionCaptureEnabled = true
            }

            self.session.commitConfiguration()

            let minS = max(device.activeFormat.minExposureDuration.seconds, 1.0 / 10000.0)
            let maxS = device.activeFormat.maxExposureDuration.seconds
            let minI = device.activeFormat.minISO
            let maxI = device.activeFormat.maxISO

            DispatchQueue.main.async {
                self.minShutter = minS
                self.maxShutter = maxS
                self.minISO = minI
                self.maxISO = maxI
                self.shutterSpeed = min(max(self.shutterSpeed, minS), maxS)
                self.iso = min(max(self.iso, minI), maxI)
                self.activeLens = (lens == .builtInUltraWideCamera) ? "0.5x" : "1x"
            }

            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    func switchLens() {
        let nextLens: AVCaptureDevice.DeviceType = (activeLens == "1x") ? .builtInUltraWideCamera : .builtInWideAngleCamera
        configureSession(lens: nextLens)
    }

    func setAutoExposure() {
        isAutoExposure = true
        sessionQueue.async {
            guard let device = self.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func applyManualExposure(duration: Double? = nil, newISO: Float? = nil) {
        isAutoExposure = false
        if let d = duration { shutterSpeed = min(max(d, minShutter), maxShutter) }
        if let i = newISO { iso = min(max(i, minISO), maxISO) }

        let targetDuration = CMTime(seconds: shutterSpeed, preferredTimescale: 1_000_000_000)
        let targetISO = iso

        sessionQueue.async {
            guard let device = self.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                device.setExposureModeCustom(duration: targetDuration, iso: targetISO, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func setFocusMode(manual: Bool) {
        isManualFocus = manual
        sessionQueue.async {
            guard let device = self.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if manual {
                    device.setFocusModeLocked(lensPosition: self.lensPosition, completionHandler: nil)
                } else if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func applyManualFocus(_ position: Float) {
        isManualFocus = true
        lensPosition = min(max(position, 0.0), 1.0)
        let pos = lensPosition
        sessionQueue.async {
            guard let device = self.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                device.setFocusModeLocked(lensPosition: pos, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func tapToFocus(at point: CGPoint) {
        isManualFocus = false
        sessionQueue.async {
            guard let device = self.currentDevice, device.isFocusPointOfInterestSupported else { return }
            do {
                try device.lockForConfiguration()
                device.focusPointOfInterest = point
                device.focusMode = .autoFocus
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func triggerCapture() {
        guard countdownRemaining == 0 else { return }
        if timerSeconds == 0 {
            capturePhoto()
        } else {
            countdownRemaining = timerSeconds
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] t in
                guard let self = self else { return }
                if self.countdownRemaining > 1 {
                    self.countdownRemaining -= 1
                } else {
                    t.invalidate()
                    self.countdownRemaining = 0
                    self.capturePhoto()
                }
            }
        }
    }

    private func capturePhoto() {
        sessionQueue.async {
            let settings: AVCapturePhotoSettings
            if self.isRAWEnabled,
               let rawType = self.photoOutput.availableRawPhotoPixelFormatTypes.first {
                settings = AVCapturePhotoSettings(rawPixelFormatType: rawType)
            } else {
                settings = AVCapturePhotoSettings()
            }
            settings.isHighResolutionPhotoEnabled = true
            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else { return }

        if let image = UIImage(data: data) {
            DispatchQueue.main.async { self.lastThumbnail = image }
        }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }
        }
    }

    // Formats shutter speed cleanly (e.g., "1/250s" or "1.0s")
    var formattedShutter: String {
        if shutterSpeed >= 0.5 {
            return String(format: "%.1fs", shutterSpeed)
        } else {
            let denom = max(1, Int(round(1.0 / shutterSpeed)))
            return "1/\(denom)s"
        }
    }
}
