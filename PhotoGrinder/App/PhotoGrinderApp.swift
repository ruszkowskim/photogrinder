import SwiftUI

@main
struct PhotoGrinderApp: App {
    @State private var photoService = PhotoLibraryService()

    var body: some Scene {
        WindowGroup {
            RootView(photoService: photoService)
                .preferredColorScheme(.dark)
        }
    }
}
