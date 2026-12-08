import CommaDashCamCore
import SwiftUI

struct CanvasTextPanel: View {
  let text: String
  let width: Int
  let height: Int
  @State private var image: CGImage?

  private struct RasterKey: Equatable, Sendable {
    let text: String
    let width: Int
    let height: Int
  }

  var body: some View {
    Color.clear
      .overlay {
        if let image {
          Image(decorative: image, scale: 1)
            .resizable()
        }
      }
      .accessibilityLabel(text)
      .task(id: RasterKey(text: text, width: width, height: height)) {
        let key = RasterKey(text: text, width: width, height: height)
        do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
        let result = await Task.detached(priority: .userInitiated) {
          let scale = min(1, 4096.0 / Double(max(key.width, key.height)))
          return CanvasTextRasterizer.render(
            text: key.text,
            width: max(1, Int((Double(key.width) * scale).rounded(.up))),
            height: max(1, Int((Double(key.height) * scale).rounded(.up))),
            scale: scale
          )
        }.value
        guard !Task.isCancelled else { return }
        image = result
      }
  }
}
