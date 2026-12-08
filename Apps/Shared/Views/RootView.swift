import SwiftUI
#if os(iOS)
import UIKit
#endif
import RemotePlayKit

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            // Removed (not just hidden) while streaming, so its window toolbar goes away on Mac too.
            if model.session == nil {
                if model.hasOnboarded {
                    NavigationStack { ConsolesView() }
                        .transition(.opacity)
                } else {
                    FirstLaunchView()
                        .transition(.opacity)
                }
            }

            if let session = model.session {
                StreamContainerView(session: session)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(Motion.firstFrame, value: model.session?.id)
        .animation(Motion.reducedFade, value: model.hasOnboarded)
        .tint(Palette.accent)
        .task { model.controllers.start() }
        .onChange(of: scenePhase) { _, phase in
            // Keep the session for the grace period ("Keep session when I leave"), then end it cleanly.
            switch phase {
            case .background: model.appDidEnterBackground()
            case .active: model.appWillEnterForeground()
            default: break
            }
        }
        #if os(macOS)
        .frame(minWidth: 640, minHeight: 400)
        // The Mac keeps streaming when minimized (no background teardown there), so closing the window ends it.
        .onDisappear { if model.session != nil { model.endSession() } }
        #endif
    }
}
