import SwiftUI

struct HoverPreviewView: View {
    @ObservedObject var cameraManager: CameraManager
    var onHoverChange: (Bool) -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch cameraManager.status {
            case .running:
                CameraPreviewView(cameraManager: cameraManager)
                    .ignoresSafeArea()
            case .ready:
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .tint(.white)
            case .noDevice:
                Image(systemName: "video.slash")
                    .font(.system(size: 22))
                    .foregroundColor(.white.opacity(0.7))
            case .unauthorized:
                Image(systemName: "lock.fill")
                    .font(.system(size: 22))
                    .foregroundColor(.white.opacity(0.7))
            }
        }
        .frame(width: 220, height: 160)
        .onHover { onHoverChange($0) }
    }
}
