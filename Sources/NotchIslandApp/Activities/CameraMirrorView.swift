import AppKit
import AVFoundation
import IslandCore
import IslandPlatform
import SwiftUI

struct CameraMirrorView: View {
    let controller: IslandController

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isActionHovered = false
    @State private var isPreviewHovered = false
    @State private var isCloseHovered = false

    private static let previewHeight: CGFloat = 196
    private static let cornerRadius: CGFloat = 20

    init(controller: IslandController) {
        self.controller = controller
    }

    private var service: CameraMirrorService { controller.hub.camera }

    var body: some View {
        Group {
            switch service.authorization {
            case .authorized:
                authorizedPreview
            case .notDetermined:
                permissionCard(
                    symbol: "camera.fill",
                    title: "Camera Mirror",
                    detail: "Check yourself before a call. Video stays on your Mac and is never recorded.",
                    buttonTitle: "Allow Camera"
                ) {
                    controller.send(.backgroundTapped)
                    Task { @MainActor in
                        _ = await service.requestAccess()
                        if service.authorization == .authorized {
                            service.start()
                        }
                    }
                }
            case .denied:
                permissionCard(
                    symbol: "video.slash.fill",
                    title: "Camera Access Off",
                    detail: "Allow NotchIsland to use the camera in System Settings.",
                    buttonTitle: "Open System Settings"
                ) {
                    controller.send(.backgroundTapped)
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity)
        .onAppear {
            if service.authorization == .authorized {
                service.start()
            }
        }
        .onChange(of: service.authorization) { _, status in
            if status == .authorized {
                service.start()
            }
        }
        .onDisappear {
            service.stop()
        }
    }

    private var authorizedPreview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .fill(.white.opacity(0.05))

            if !service.isRunning {
                Image(systemName: "camera.fill")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(.white.opacity(0.28))
                    .accessibilityHidden(true)
            }

            CameraPreviewLayerView(previewLayer: service.previewLayer, cornerRadius: Self.cornerRadius)
                .opacity(service.isRunning ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: service.isRunning)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.previewHeight)
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
            Text("Mirror")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.84))
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(
                    Capsule()
                        .fill(.black.opacity(0.46))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.75))
                )
                .padding(10)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            if isPreviewHovered {
                Button {
                    controller.send(.selectTab(.now))
                } label: {
                    Image(systemName: MediaSymbols.close)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(.black.opacity(isCloseHovered ? 0.68 : 0.48))
                                .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.75))
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(IslandPressButtonStyle())
                .onHover { isCloseHovered = $0 }
                .padding(10)
                .transition(.opacity)
                .accessibilityLabel("Close camera mirror")
            }
        }
        .onHover { isPreviewHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isPreviewHovered)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Camera mirror")
    }

    private func permissionCard(
        symbol: String,
        title: String,
        detail: String,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 10) {
            Circle()
                .fill(.white.opacity(0.09))
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(.white.opacity(0.76))
                }
                .accessibilityHidden(true)

            VStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.62))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 320)
            }

            Button(action: action) {
                Text(buttonTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(Capsule().fill(.white.opacity(isActionHovered ? 0.22 : 0.14)))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandPressButtonStyle())
            .onHover { isActionHovered = $0 }
            .padding(.top, 2)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .frame(height: Self.previewHeight)
        .background(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .fill(.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                        .strokeBorder(.white.opacity(0.10), lineWidth: 1)
                )
        )
        .overlay(alignment: .topLeading) {
            Text("Mirror")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.50))
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .allowsHitTesting(false)
        }
    }
}

private struct CameraPreviewLayerView: NSViewRepresentable {
    let previewLayer: AVCaptureVideoPreviewLayer
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> CameraPreviewHostView {
        let view = CameraPreviewHostView()
        view.attach(layer: previewLayer, cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ nsView: CameraPreviewHostView, context: Context) {
        nsView.attach(layer: previewLayer, cornerRadius: cornerRadius)
    }

    final class CameraPreviewHostView: NSView {
        private weak var hostedLayer: AVCaptureVideoPreviewLayer?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.backgroundColor = NSColor.black.cgColor
        }

        required init?(coder: NSCoder) { nil }

        func attach(layer previewLayer: AVCaptureVideoPreviewLayer, cornerRadius: CGFloat) {
            layer?.cornerRadius = cornerRadius
            layer?.cornerCurve = .continuous
            if hostedLayer !== previewLayer || previewLayer.superlayer !== self.layer {
                hostedLayer?.removeFromSuperlayer()
                previewLayer.removeFromSuperlayer()
                previewLayer.videoGravity = .resizeAspectFill
                self.layer?.addSublayer(previewLayer)
                hostedLayer = previewLayer
            }
            updateLayerFrame()
        }

        override func layout() {
            super.layout()
            updateLayerFrame()
        }

        private func updateLayerFrame() {
            guard let hostedLayer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hostedLayer.frame = bounds
            CATransaction.commit()
        }
    }
}
