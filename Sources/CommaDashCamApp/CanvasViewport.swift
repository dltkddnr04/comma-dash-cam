import AppKit
import SwiftUI

struct CanvasViewport<Content: View>: View {
  let aspectRatio: Double
  let documentSize: CGSize
  @ViewBuilder let content: (CGSize) -> Content
  @State private var zoom: Zoom = .fit

  private enum Zoom: String, CaseIterable, Identifiable {
    case fit = "Fit"
    case quarter = "25%"
    case half = "50%"
    case actual = "100%"
    case double = "200%"

    var id: Self { self }

    var scale: CGFloat? {
      switch self {
      case .fit: nil
      case .quarter: 0.25
      case .half: 0.5
      case .actual: 1
      case .double: 2
      }
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      GeometryReader { proxy in
        let size = canvasSize(in: proxy.size)
        ScrollView([.horizontal, .vertical]) {
          content(size)
            .frame(width: size.width, height: size.height)
            .frame(minWidth: max(0, proxy.size.width - 32), minHeight: max(0, proxy.size.height - 32))
            .padding(16)
        }
      }
      Divider()
      Picker("Canvas Zoom", selection: $zoom) {
        ForEach(Zoom.allCases) { level in Text(level.rawValue).tag(level) }
      }
      .pickerStyle(.segmented)
      .controlSize(.small)
      .padding(8)
      .background(.bar)
    }
    .background(Color(nsColor: .underPageBackgroundColor))
  }

  private func canvasSize(in bounds: CGSize) -> CGSize {
    if let scale = zoom.scale {
      return CGSize(width: documentSize.width * scale, height: documentSize.height * scale)
    }
    let ratio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 1
    let width = min(max(0, bounds.width - 32), max(0, bounds.height - 32) * ratio)
    return CGSize(width: width, height: width / ratio)
  }
}
