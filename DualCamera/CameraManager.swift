import AVFoundation
import CoreImage
import Photos
import UIKit

enum CaptureMode: String, CaseIterable, Identifiable {
    case highFrameRate = "1080p60 优先"
    case highQuality = "4K30 优先"

    var id: String { rawValue }

    var targetWidth: Int32 {
        switch self {
        case .highFrameRate: return 1920
        case .highQuality: return 3840
        }
    }

    var targetHeight: Int32 {
        switch self {
        case .highFrameRate: return 1080
        case .highQuality: return 2160
        }
    }

    var targetFPS: Double {
        switch self {
        case .highFrameRate: return 60
        case .highQuality: return 30
        }
    }

    /// Portrait output size (width x height).
    var outputSize: CGSize {
        switch self {
        case .highFrameRate: return CGSize(width: 1080, height: 1920)
        case .highQuality: return CGSize(width: 2160, height: 3840)
        }
    }

    var videoBitRate: Int {
        switch self {
        case .highFrameRate: return 24_000_000
        case .highQuality: return 45_000_000
        }
    }
}

final class CameraManager: NSObject, ObservableObject {
    @Published var statusText: String = "正在启动双摄…"
    @Published var formatText: String = ""
    @Published var probeText: String = "尚未探测"
    @Published var isRecording: Bool = false
    @Published var recordingSeconds: Int = 0
    @Published var mode: CaptureMode = .highFrameRate
    @Published var rearIsMain: Bool = true
    @Published var rearUltraWide: Bool = false

    let session = AVCaptureMultiCamSession()

    // Preview layers are owned here so their connections can be rebuilt
    // when the rear lens or mode changes.
    let backPreviewLayer: AVCaptureVideoPreviewLayer
    let frontPreviewLayer: AVCaptureVideoPreviewLayer

    private let sessionQueue = DispatchQueue(label: "dualcamera.session")
    private let captureQueue = DispatchQueue(label: "dualcamera.capture")

    private var backDevice: AVCaptureDevice?
    private var frontDevice: AVCaptureDevice?
    private var backInput: AVCaptureDeviceInput?
    private var frontInput: AVCaptureDeviceInput?
    private var backOutput: AVCaptureVideoDataOutput?
    private var frontOutput: AVCaptureVideoDataOutput?
    private var audioOutput: AVCaptureAudioDataOutput?

    private var latestBackImage: CIImage?
    private var latestFrontImage: CIImage?

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private var writer: AVAssetWriter?
    private var writerVideoInput: AVAssetWriterInput?
    private var writerAudioInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var writerURL: URL?
    private var writerStarted = false
    private var recordingStartTime: CMTime?
    private var timer: Timer?

    override init() {
        backPreviewLayer = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
        frontPreviewLayer = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
        super.init()
        backPreviewLayer.videoGravity = .resizeAspectFill
        frontPreviewLayer.videoGravity = .resizeAspectFill
    }

    // MARK: - Lifecycle

    func start() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] videoOK in
            AVCaptureDevice.requestAccess(for: .audio) { audioOK in
                guard let self = self else { return }
                if !videoOK {
                    self.setStatus("没有相机权限，请到 设置 > 隐私与安全性 > 相机 里打开")
                    return
                }
                if !audioOK {
                    self.setStatus("没有麦克风权限，视频将没有声音")
                }
                self.sessionQueue.async {
                    self.configureSession()
                }
            }
        }
    }

    func setMode(_ newMode: CaptureMode) {
        guard !isRecording, newMode != mode else { return }
        mode = newMode
        sessionQueue.async { [weak self] in
            self?.configureSession()
        }
    }

    func toggleRearLens() {
        guard !isRecording else { return }
        rearUltraWide.toggle()
        sessionQueue.async { [weak self] in
            self?.configureSession()
        }
    }

    func swapMainCamera() {
        rearIsMain.toggle()
    }

    // MARK: - Session configuration

    private func configureSession() {
        guard AVCaptureMultiCamSession.isMultiCamSupported else {
            setStatus("这台设备不支持多摄像头同时工作")
            return
        }

        let rearType: AVCaptureDevice.DeviceType = rearUltraWide ? .builtInUltraWideCamera : .builtInWideAngleCamera
        guard let back = AVCaptureDevice.default(rearType, for: .video, position: .back),
              let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            setStatus("找不到前/后摄像头")
            return
        }
        backDevice = back
        frontDevice = front

        let backPick = pickFormat(for: back, mode: mode)
        let frontPick = pickFormat(for: front, mode: mode)
        applyFormat(backPick, to: back)
        applyFormat(frontPick, to: front)

        session.beginConfiguration()

        // Remove previous inputs/outputs and preview connections.
        for connection in session.connections {
            session.removeConnection(connection)
        }
        for input in session.inputs {
            session.removeInput(input)
        }
        for output in session.outputs {
            session.removeOutput(output)
        }

        do {
            let backIn = try AVCaptureDeviceInput(device: back)
            let frontIn = try AVCaptureDeviceInput(device: front)
            guard session.canAddInput(backIn), session.canAddInput(frontIn) else {
                session.commitConfiguration()
                setStatus("无法添加摄像头输入")
                return
            }
            session.addInputWithNoConnections(backIn)
            session.addInputWithNoConnections(frontIn)
            backInput = backIn
            frontInput = frontIn

            if let mic = AVCaptureDevice.default(for: .audio),
               let micIn = try? AVCaptureDeviceInput(device: mic),
               session.canAddInput(micIn) {
                session.addInputWithNoConnections(micIn)
                let audioOut = AVCaptureAudioDataOutput()
                audioOut.setSampleBufferDelegate(self, queue: captureQueue)
                if session.canAddOutput(audioOut) {
                    session.addOutputWithNoConnections(audioOut)
                    if let micPort = micIn.ports(for: .audio, sourceDeviceType: mic.deviceType, sourceDevicePosition: .unspecified).first {
                        let audioConnection = AVCaptureConnection(inputPorts: [micPort], output: audioOut)
                        if session.canAddConnection(audioConnection) {
                            session.addConnection(audioConnection)
                        }
                    }
                    audioOutput = audioOut
                }
            }

            let backOut = makeVideoOutput()
            let frontOut = makeVideoOutput()
            guard session.canAddOutput(backOut), session.canAddOutput(frontOut) else {
                session.commitConfiguration()
                setStatus("无法添加视频输出")
                return
            }
            session.addOutputWithNoConnections(backOut)
            session.addOutputWithNoConnections(frontOut)
            backOutput = backOut
            frontOutput = frontOut

            addVideoConnection(input: backIn, device: back, output: backOut, mirrored: false)
            addVideoConnection(input: frontIn, device: front, output: frontOut, mirrored: true)
            addPreviewConnection(input: backIn, device: back, layer: backPreviewLayer, mirrored: false)
            addPreviewConnection(input: frontIn, device: front, layer: frontPreviewLayer, mirrored: true)
        } catch {
            session.commitConfiguration()
            setStatus("配置失败：\(error.localizedDescription)")
            return
        }

        session.commitConfiguration()

        if !session.isRunning {
            session.startRunning()
        }

        let cost = session.hardwareCost
        let backDesc = describe(backPick)
        let frontDesc = describe(frontPick)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.formatText = "后 \(backDesc) · 前 \(frontDesc) · 硬件占用 \(String(format: "%.2f", cost))"
            self.probeText = self.buildProbeText(back: back, front: front)
            if cost > 1.0 {
                self.statusText = "当前组合超出硬件预算，请切到 1080p60 优先"
            } else if self.statusText.hasPrefix("正在启动") || self.statusText.hasPrefix("当前组合") {
                self.statusText = "双摄就绪"
            }
        }
    }

    private func makeVideoOutput() -> AVCaptureVideoDataOutput {
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: captureQueue)
        return output
    }

    private func addVideoConnection(input: AVCaptureDeviceInput, device: AVCaptureDevice, output: AVCaptureVideoDataOutput, mirrored: Bool) {
        guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: device.position).first else { return }
        let connection = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(connection) else { return }
        session.addConnection(connection)
        configureConnection(connection, mirrored: mirrored)
    }

    private func addPreviewConnection(input: AVCaptureDeviceInput, device: AVCaptureDevice, layer: AVCaptureVideoPreviewLayer, mirrored: Bool) {
        guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: device.position).first else { return }
        let connection = AVCaptureConnection(inputPorts: [port], videoPreviewLayer: layer)
        guard session.canAddConnection(connection) else { return }
        session.addConnection(connection)
        configureConnection(connection, mirrored: mirrored)
    }

    private func configureConnection(_ connection: AVCaptureConnection, mirrored: Bool) {
        // Portrait: rotate the landscape sensor image by 90 degrees.
        if connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrored
        }
    }

    // MARK: - Format picking / probing

    private struct FormatPick {
        let format: AVCaptureDevice.Format
        let width: Int32
        let height: Int32
        let fps: Double
    }

    private func pickFormat(for device: AVCaptureDevice, mode: CaptureMode) -> FormatPick {
        let candidates = device.formats.filter { $0.isMultiCamSupported }
        let pool = candidates.isEmpty ? device.formats : candidates

        var picks: [FormatPick] = pool.map { format in
            let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let maxFPS = format.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 30
            return FormatPick(format: format, width: dims.width, height: dims.height, fps: maxFPS)
        }

        // Prefer exact target size at or above target fps, then exact size,
        // then the largest size that still reaches 30 fps.
        picks.sort { a, b in
            func score(_ p: FormatPick) -> Int {
                var s = 0
                if p.width == mode.targetWidth && p.height == mode.targetHeight { s += 100 }
                if p.fps >= mode.targetFPS { s += 50 }
                if p.fps >= 30 { s += 10 }
                return s
            }
            let sa = score(a)
            let sb = score(b)
            if sa != sb { return sa > sb }
            let areaA = Int(a.width) * Int(a.height)
            let areaB = Int(b.width) * Int(b.height)
            if areaA != areaB { return areaA > areaB }
            return a.fps > b.fps
        }

        let best = picks[0]
        let fps = min(mode.targetFPS, best.fps)
        return FormatPick(format: best.format, width: best.width, height: best.height, fps: fps)
    }

    private func applyFormat(_ pick: FormatPick, to device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            device.activeFormat = pick.format
            let duration = CMTime(value: 1, timescale: Int32(pick.fps.rounded()))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
        } catch {
            setStatus("设置摄像头格式失败：\(error.localizedDescription)")
        }
    }

    private func describe(_ pick: FormatPick) -> String {
        "\(pick.width)×\(pick.height)@\(Int(pick.fps.rounded()))"
    }

    private func buildProbeText(back: AVCaptureDevice, front: AVCaptureDevice) -> String {
        func lines(for device: AVCaptureDevice, title: String) -> String {
            var seen = Set<String>()
            var rows: [String] = []
            for format in device.formats where format.isMultiCamSupported {
                let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                let maxFPS = format.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 0
                let key = "\(dims.width)×\(dims.height)@\(Int(maxFPS.rounded()))"
                if seen.insert(key).inserted {
                    rows.append(key)
                }
            }
            rows.sort()
            return title + "（双摄可用格式）\n" + rows.joined(separator: "\n")
        }
        return lines(for: back, title: "后摄") + "\n\n" + lines(for: front, title: "前摄")
    }

    // MARK: - Recording

    func toggleRecording() {
        if isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private func startRecording() {
        let size = mode.outputSize
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("dualcamera-\(Int(Date().timeIntervalSince1970)).mov")
        try? FileManager.default.removeItem(at: url)

        do {
            let assetWriter = try AVAssetWriter(outputURL: url, fileType: .mov)

            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: mode.videoBitRate,
                    AVVideoMaxKeyFrameIntervalKey: Int(mode.targetFPS)
                ]
            ]
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            videoInput.expectsMediaDataInRealTime = true

            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: videoInput,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: Int(size.width),
                    kCVPixelBufferHeightKey as String: Int(size.height)
                ]
            )

            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 128000
            ]
            let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            audioInput.expectsMediaDataInRealTime = true

            guard assetWriter.canAdd(videoInput), assetWriter.canAdd(audioInput) else {
                setStatus("无法创建录制文件")
                return
            }
            assetWriter.add(videoInput)
            assetWriter.add(audioInput)

            captureQueue.sync {
                writer = assetWriter
                writerVideoInput = videoInput
                writerAudioInput = audioInput
                pixelBufferAdaptor = adaptor
                writerURL = url
                writerStarted = false
                recordingStartTime = nil
            }

            isRecording = true
            recordingSeconds = 0
            setStatus("录制中…")
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.recordingSeconds += 1
            }
        } catch {
            setStatus("创建录制失败：\(error.localizedDescription)")
        }
    }

    private func stopRecording() {
        timer?.invalidate()
        timer = nil
        isRecording = false

        var assetWriter: AVAssetWriter?
        var url: URL?
        var wasStarted = false
        // Wait for any in-flight frame append to finish before closing inputs.
        captureQueue.sync {
            assetWriter = writer
            url = writerURL
            wasStarted = writerStarted
            writerVideoInput?.markAsFinished()
            writerAudioInput?.markAsFinished()
            writer = nil
            writerVideoInput = nil
            writerAudioInput = nil
            pixelBufferAdaptor = nil
            writerURL = nil
            writerStarted = false
            recordingStartTime = nil
        }
        guard let assetWriter = assetWriter, let url = url else { return }
        guard wasStarted else {
            setStatus("录制太短，没有保存")
            try? FileManager.default.removeItem(at: url)
            return
        }

        setStatus("正在保存到相册…")
        assetWriter.finishWriting { [weak self] in
            guard let self = self else { return }
            if assetWriter.status == .completed {
                self.saveToPhotos(url: url)
            } else {
                self.setStatus("录制失败：\(assetWriter.error?.localizedDescription ?? "未知错误")")
            }
        }
    }

    private func saveToPhotos(url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] status in
            guard let self = self else { return }
            guard status == .authorized || status == .limited else {
                self.setStatus("没有相册权限，视频留在临时文件：\(url.lastPathComponent)")
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            } completionHandler: { success, error in
                if success {
                    self.setStatus("已保存到相册")
                    try? FileManager.default.removeItem(at: url)
                } else {
                    self.setStatus("保存失败：\(error?.localizedDescription ?? "未知错误")")
                }
            }
        }
    }

    private func setStatus(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.statusText = text
        }
    }
}

// MARK: - Sample buffer handling / compositing

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            appendAudio(sampleBuffer)
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        let isBack = (output === backOutput)
        if isBack {
            latestBackImage = image
        } else {
            latestFrontImage = image
        }

        guard isRecording else { return }
        // Composite on the main camera's frames so output fps follows it.
        let mainIsBack = rearIsMain
        guard isBack == mainIsBack else { return }
        guard let back = latestBackImage, let front = latestFrontImage else { return }

        appendComposite(back: back, front: front, pts: pts)
    }

    private func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        guard isRecording, writerStarted,
              let input = writerAudioInput, input.isReadyForMoreMediaData,
              let start = recordingStartTime else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard CMTimeCompare(pts, start) >= 0 else { return }
        input.append(sampleBuffer)
    }

    private func appendComposite(back: CIImage, front: CIImage, pts: CMTime) {
        guard let assetWriter = writer,
              let videoInput = writerVideoInput,
              let adaptor = pixelBufferAdaptor else { return }

        if !writerStarted {
            guard assetWriter.startWriting() else {
                setStatus("录制启动失败：\(assetWriter.error?.localizedDescription ?? "未知错误")")
                return
            }
            assetWriter.startSession(atSourceTime: pts)
            recordingStartTime = pts
            writerStarted = true
        }

        guard videoInput.isReadyForMoreMediaData,
              let pool = adaptor.pixelBufferPool else { return }

        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        guard status == kCVReturnSuccess, let buffer = pixelBuffer else { return }

        let size = mode.outputSize
        let mainImage = rearIsMain ? back : front
        let pipImage = rearIsMain ? front : back

        let mainFitted = aspectFill(mainImage, to: CGRect(origin: .zero, size: size))

        // Picture-in-picture: width = 30% of output, 9:16, top-right with margin.
        let pipWidth = size.width * 0.30
        let pipHeight = pipWidth * 16.0 / 9.0
        let margin = size.width * 0.04
        let pipRect = CGRect(
            x: size.width - pipWidth - margin,
            y: size.height - pipHeight - margin * 2,
            width: pipWidth,
            height: pipHeight
        )
        let pipFitted = aspectFill(pipImage, to: pipRect)

        // White border behind the PiP.
        let borderRect = pipRect.insetBy(dx: -4, dy: -4)
        let border = CIImage(color: .white).cropped(to: borderRect)

        let composite = pipFitted
            .composited(over: border)
            .composited(over: mainFitted)

        ciContext.render(composite, to: buffer)
        adaptor.append(buffer, withPresentationTime: pts)
    }

    /// Scale + center-crop an image to fill the target rect.
    private func aspectFill(_ image: CIImage, to rect: CGRect) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        let scale = max(rect.width / extent.width, rect.height / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let dx = rect.midX - scaled.extent.midX
        let dy = rect.midY - scaled.extent.midY
        let moved = scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))
        return moved.cropped(to: rect)
    }
}
