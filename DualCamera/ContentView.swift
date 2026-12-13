import AVFoundation
import SwiftUI

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @State private var showProbe = false
    @State private var pulse = false
    @Namespace private var modeNamespace

    private let accent = Color(red: 1.0, green: 0.32, blue: 0.28)
    private let accent2 = Color(red: 1.0, green: 0.62, blue: 0.20)

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Main preview + picture-in-picture.
            ZStack(alignment: .topTrailing) {
                PreviewView(layer: camera.rearIsMain ? camera.backPreviewLayer : camera.frontPreviewLayer)
                    .ignoresSafeArea()

                pipView
                    .padding(.top, 108)
                    .padding(.trailing, 16)
            }
            .id(camera.rearIsMain ? "rear-main" : "front-main")

            // Top and bottom scrims for legibility.
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color.black.opacity(0.55), Color.clear],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 170)
                Spacer()
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.65)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(height: 300)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                controlDeck
            }
        }
        .onAppear {
            camera.start()
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .sheet(isPresented: $showProbe) {
            probeSheet
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center) {
                HStack(spacing: 7) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7)
                            .fill(LinearGradient(colors: [accent, accent2],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 26, height: 26)
                        Image(systemName: "camera.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("双摄")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                        Text("DUAL CAM")
                            .font(.system(size: 8, weight: .semibold))
                            .tracking(2)
                            .foregroundColor(.white.opacity(0.65))
                    }
                }

                Spacer()

                if camera.isRecording {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(accent)
                            .frame(width: 9, height: 9)
                            .opacity(pulse ? 0.25 : 1.0)
                        Text(timeString(camera.recordingSeconds))
                            .font(.system(size: 15, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                }
            }

            if !camera.formatText.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 11, weight: .semibold))
                    Text(camera.formatText)
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundColor(.white.opacity(0.92))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.35), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
    }

    // MARK: - Picture in picture

    private var pipView: some View {
        ZStack(alignment: .bottomLeading) {
            PreviewView(layer: camera.rearIsMain ? camera.frontPreviewLayer : camera.backPreviewLayer)
                .frame(width: 116, height: 206)

            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 9, weight: .bold))
                Text(camera.rearIsMain ? "前摄" : "后摄")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.45), in: Capsule())
            .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(
                    LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.25)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1.5
                )
        )
        .shadow(color: Color.black.opacity(0.45), radius: 16, x: 0, y: 8)
        .onTapGesture {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                camera.swapMainCamera()
            }
        }
    }

    // MARK: - Bottom control deck

    private var controlDeck: some View {
        VStack(spacing: 18) {
            modeSelector

            HStack(alignment: .center) {
                deckButton(
                    title: camera.rearUltraWide ? "0.5×" : "1×",
                    subtitle: "后摄",
                    systemImage: "camera.aperture",
                    disabled: camera.isRecording
                ) {
                    camera.toggleRearLens()
                }

                Spacer()

                recordButton

                Spacer()

                deckButton(
                    title: "探测",
                    subtitle: "格式",
                    systemImage: "chart.bar.fill",
                    disabled: false
                ) {
                    showProbe = true
                }
            }

            Text(camera.statusText)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.75))
                .lineLimit(1)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(Color.white.opacity(0.22), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.35), radius: 24, x: 0, y: 10)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private var modeSelector: some View {
        HStack(spacing: 4) {
            ForEach(CaptureMode.allCases) { mode in
                let selected = camera.mode == mode
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                        camera.setMode(mode)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: mode == .highFrameRate ? "bolt.fill" : "4k.tv.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text(mode == .highFrameRate ? "1080p · 60帧" : "4K · 30帧")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(selected ? .white : .white.opacity(0.65))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background {
                        if selected {
                            Capsule()
                                .fill(LinearGradient(colors: [accent, accent2],
                                                     startPoint: .leading, endPoint: .trailing))
                                .matchedGeometryEffect(id: "mode-pill", in: modeNamespace)
                        }
                    }
                }
                .disabled(camera.isRecording)
            }
        }
        .padding(4)
        .background(Color.black.opacity(0.35), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
    }

    private var recordButton: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                camera.toggleRecording()
            }
        } label: {
            ZStack {
                Circle()
                    .stroke(
                        LinearGradient(colors: [accent, accent2],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 4
                    )
                    .frame(width: 82, height: 82)
                    .shadow(color: accent.opacity(0.45), radius: 14, x: 0, y: 4)

                if camera.isRecording {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accent)
                        .frame(width: 36, height: 36)
                } else {
                    Circle()
                        .fill(LinearGradient(colors: [accent, accent2],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 66, height: 66)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func deckButton(title: String, subtitle: String, systemImage: String,
                            disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                Text(subtitle)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(.white.opacity(0.6))
            }
            .foregroundColor(.white)
            .frame(width: 64, height: 64)
            .background(Color.white.opacity(0.12), in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 1))
            .opacity(disabled ? 0.35 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: - Probe sheet

    private var probeSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(LinearGradient(colors: [accent, accent2],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 38, height: 38)
                        Image(systemName: "chart.bar.fill")
                            .foregroundColor(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("双摄格式探测")
                            .font(.headline)
                        Text("这台 iPhone 实际支持的档位")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                if !camera.formatText.isEmpty {
                    Text(camera.formatText)
                        .font(.system(.subheadline, design: .monospaced))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                Text(camera.probeText)
                    .font(.system(.footnote, design: .monospaced))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(20)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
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
