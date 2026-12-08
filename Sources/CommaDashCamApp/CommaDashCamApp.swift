import SwiftUI

@main
struct CommaDashCamApp: App {
  var body: some Scene {
    WindowGroup("Comma Dash Cam") {
      RouteLibraryWindow()
        .frame(minWidth: 920, minHeight: 600)
    }
  }
}
