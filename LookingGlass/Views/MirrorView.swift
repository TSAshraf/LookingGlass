import AppKit
import SwiftUI

struct MirrorView: View {
    @ObservedObject var cameraManager: CameraManager
    var onDetach: (() -> Void)? = nil
    @State private var showFlash = false
    @State private var dragArmed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            content

            if cameraManager.countdownRemaining > 0 {
                Text("\(cameraManager.countdownRemaining)")
                    .font(.system(size: 96, weight: .light, design: .rounded))
                    .foregroundColor(.white)
                    .shadow(color: .black.opacity(0.55), radius: 8)
                    .id(cameraManager.countdownRemaining)
                    .transition(.scale.combined(with: .opacity))
                    .animation(.easeOut(duration: 0.25), value: cameraManager.countdownRemaining)
            }

            if showFlash {
                Color.white.opacity(0.85).ignoresSafeArea()
            }

            VStack {
                Spacer()
                if let message = cameraManager.statusMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.55), in: Capsule())
                        .padding(.bottom, 8)
                        .transition(.opacity)
                }
                captureButton
                    .padding(.bottom, 14)
            }
        }
        .frame(minWidth: 240, idealWidth: 360, minHeight: 200, idealHeight: 320)
        .animation(.easeInOut(duration: 0.2), value: cameraManager.statusMessage)
    }

    @ViewBuilder
    private var content: some View {
        switch cameraManager.status {
        case .running:
            CameraPreviewView(cameraManager: cameraManager)
                .ignoresSafeArea()
        case .ready:
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.large)
                .tint(.white)
        case .noDevice:
            VStack(spacing: 8) {
                Image(systemName: "video.slash")
                    .font(.system(size: 28))
                    .foregroundColor(.white.opacity(0.7))
                Text("No camera available")
                    .foregroundColor(.white)
            }
        case .unauthorized:
            VStack(spacing: 12) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.white.opacity(0.7))
                Text("Camera access required")
                    .foregroundColor(.white)
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
    }

    private var captureButton: some View {
        Button(action: capturePhoto) {
            ZStack {
                Circle()
                    .stroke(Color.white, lineWidth: 3)
                    .frame(width: 52, height: 52)
                Circle()
                    .fill(Color.white)
                    .frame(width: 42, height: 42)
            }
            .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
        }
        .buttonStyle(.plain)
        .disabled(cameraManager.status != .running || cameraManager.countdownRemaining > 0)
        .opacity(cameraManager.status == .running && cameraManager.countdownRemaining == 0 ? 1 : 0.4)
        .keyboardShortcut(.space, modifiers: [])
    }

    private func capturePhoto() {
        let willCountdown = cameraManager.selfTimerSeconds > 0
        cameraManager.capture()
        if !willCountdown {
            withAnimation(.easeOut(duration: 0.08)) { showFlash = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                withAnimation(.easeInOut(duration: 0.25)) { showFlash = false }
            }
        }
    }
}
