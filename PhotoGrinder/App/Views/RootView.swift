import Photos
import SwiftUI

struct RootView: View {
    @Bindable var photoService: PhotoLibraryService
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if photoService.isAuthorized {
                MonthBrowserView(photoService: photoService)
            } else {
                PhotoPermissionView(photoService: photoService)
            }
        }
        .task {
            if photoService.isAuthorized && photoService.monthBuckets.isEmpty {
                await photoService.loadLibrary()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                let wasAuthorized = photoService.isAuthorized
                photoService.refreshAuthorizationStatus()
                if !wasAuthorized && photoService.isAuthorized {
                    Task {
                        await photoService.loadLibrary()
                    }
                }
            }
        }
    }
}
