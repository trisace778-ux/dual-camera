import AVFoundation
import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @State private var showProbe = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Main preview + picture-in-picture. The id forces a rebuild
            // when main/PiP swap so preview layers reparent cleanly.
            ZStack(alignment: .topTrailing) {
                PreviewView(layer: camera.rearIsMain ? camera.backPreviewLayer : camera.frontPreviewLayer)
                    .ignoresSafeArea()

                PreviewView(layer: camera.rearIsMain ? camera.frontPreviewLayer : camera.backPreviewLayer)
                    .frame(width: 117, height: 208)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.white, lineWidth: 2)
                    )
                    .padding(.top, 64)
                    .padding(.trailing, 16)
                    .onTapGesture {
                        camera.swapMainCamera()
                    }
            }
            .id(camera.rearIsMain ? "rear-main" : "front-main")

            VStack {
                VStack(spacing: 6) {
                    Text(camera.statusText)
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                    if !camera.formatText.isEmpty {
                        Text(camera.formatText)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.85))
                    }
                    if camera.isRecording {
                        Text(timeString(camera.recordingSeconds))
                            .font(.headline.monospacedDigit())
                            .foregroundColor(.red)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.45))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.top, 8)

                Spacer()

                Picker("模式", selection: Binding(
                    get: { camera.mode },
                    set: { camera.setMode($0) }
                )) {
                    ForEach(CaptureMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(camera.isRecording)
                .padding(.horizontal, 24)

                HStack(spacing: 36) {
                    Button {
                        camera.toggleRearLens()
                    } label: {
                        Text(camera.rearUltraWide ? "0.5x" : "1x")
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(width: 52, height: 52)
                            .background(Color.white.opacity(0.2))
                            .clipShape(Circle())
                    }
                    .disabled(camera.isRecording)

                    Button {
                        camera.toggleRecording()
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(Color.white, lineWidth: 4)
                                .frame(width: 76, height: 76)
                            if camera.isRecording {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.red)
                                    .frame(width: 34, height: 34)
                            } else {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 62, height: 62)
                            }
                        }
                    }

                    Button {
                        showProbe = true
                    } label: {
                        Text("探测")
                            .font(.headline)
                            .foregroundColor(.white)
                            .frame(width: 52, height: 52)
                            .background(Color.white.opacity(0.2))
                            .clipShape(Circle())
                    }
                }
                .padding(.vertical, 20)
            }
        }
        .onAppear {
            camera.start()
        }
        .sheet(isPresented: $showProbe) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("这台 iPhone 的双摄可用格式")
                        .font(.headline)
                    Text(camera.formatText)
                        .font(.subheadline)
                    Text(camera.probeText)
                        .font(.system(.footnote, design: .monospaced))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func timeString(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

struct PreviewView: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeUIView(context: Context) -> PreviewUIView {
        PreviewUIView(previewLayer: layer)
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        uiView.setPreviewLayer(layer)
    }
}

final class PreviewUIView: UIView {
    private var previewLayer: AVCaptureVideoPreviewLayer

    init(previewLayer: AVCaptureVideoPreviewLayer) {
        self.previewLayer = previewLayer
        super.init(frame: .zero)
        backgroundColor = .black
        layer.addSublayer(previewLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setPreviewLayer(_ newLayer: AVCaptureVideoPreviewLayer) {
        guard newLayer !== previewLayer else { return }
        previewLayer.removeFromSuperlayer()
        previewLayer = newLayer
        layer.addSublayer(previewLayer)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
    }
}
