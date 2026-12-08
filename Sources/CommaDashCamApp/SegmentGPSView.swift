import CommaDashCamCore
import SwiftUI

/// A local, offline plot of the valid GPS fixes decoded from one selected log.
/// Points are deliberately not joined: missing or invalid intervals must not
/// look like a measured road path.
struct SegmentGPSView: View {
  let file: FileObservation
  let libraryRoot: URL?

  @State private var fixes: [RouteGPSFix]?
  @State private var errorMessage: String?
  @State private var isLoading = false
  @State private var loadTask: Task<Void, Never>?

  private var sourceURL: URL? {
    if let relative = file.libraryRelativePath {
      return libraryRoot?.appendingPathComponent(relative)
    }
    return file.sourceURL
  }

  private var validFixes: [RouteGPSFix] {
    (fixes ?? []).filter {
      $0.latitude.isFinite && $0.longitude.isFinite
        && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .firstTextBaseline) {
        VStack(alignment: .leading, spacing: 3) {
          Text("GPS Fixes")
            .font(.headline)
          Text(file.filename)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        Spacer()
        if isLoading {
          Button("Cancel", role: .cancel) { loadTask?.cancel() }
        } else if fixes != nil {
          Button("Reload", systemImage: "arrow.clockwise", action: loadGPS)
        }
      }

      Divider()

      if isLoading {
        VStack(alignment: .leading, spacing: 10) {
          ProgressView()
          Text("Reading GPS fixes from the selected log…")
            .foregroundStyle(.secondary)
          Text("The source is read-only. This plot uses raw log timestamps and keeps individual fixes separate.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      } else if let errorMessage {
        ContentUnavailableView("GPS Read Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
        Button("Retry", action: loadGPS)
      } else if fixes != nil {
        if validFixes.isEmpty {
          ContentUnavailableView(
            "No Valid GPS Fixes",
            systemImage: "location.slash",
            description: Text("The selected log contains no finite latitude and longitude within geographic bounds.")
          )
        } else {
          metrics
          GPSFixPlot(fixes: validFixes)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(8)
            .background(.quaternary.opacity(0.22))
            .accessibilityLabel("Offline GPS fix plot. Points are not connected across missing intervals.")
          Text("Each dot is a decoded valid fix. Dots are not connected, so missing or invalid intervals are never presented as a continuous path.")
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      } else {
        ContentUnavailableView(
          "GPS Preview Not Loaded",
          systemImage: "point.topleft.down.to.point.bottomright.curvepath",
          description: Text("Read and plot valid GPS fixes from this RLOG or QLOG. Processing runs locally and does not change the source.")
        )
        Button("Load GPS Preview", systemImage: "location", action: loadGPS)
          .buttonStyle(.borderedProminent)
      }
      Spacer(minLength: 0)
    }
    .padding(20)
    .frame(minWidth: 430, minHeight: 380)
    .onDisappear { loadTask?.cancel() }
  }

  private var metrics: some View {
    let times = validFixes.map(\.logMonoTime)
    let low = times.min().map(String.init) ?? "Unavailable"
    let high = times.max().map(String.init) ?? "Unavailable"
    return HStack(spacing: 22) {
      LabeledContent("Valid fixes", value: validFixes.count.formatted())
      LabeledContent("Services", value: Set(validFixes.map(\.service)).sorted().joined(separator: ", "))
      VStack(alignment: .leading, spacing: 2) {
        Text("Raw logMonoTime range")
          .font(.caption)
          .foregroundStyle(.secondary)
        Text("\(low) – \(high)")
          .font(.caption.monospacedDigit())
          .textSelection(.enabled)
      }
    }
    .font(.callout)
  }

  private func loadGPS() {
    guard !isLoading else { return }
    fixes = nil
    errorMessage = nil
    isLoading = true
    loadTask = Task {
      defer {
        isLoading = false
        loadTask = nil
      }
      do {
        guard let sourceURL else { throw CocoaError(.fileNoSuchFile) }
        let client = try LogWorkerClient()
        fixes = try await client.gpsSamples(sourceURL: sourceURL, archiveMemberPath: file.archiveMemberPath)
      } catch is CancellationError {
        errorMessage = "GPS read was canceled. The source file was not changed."
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }
}

private struct GPSFixPlot: View {
  let fixes: [RouteGPSFix]

  var body: some View {
    GeometryReader { geometry in
      let points = projectedPoints(in: geometry.size)
      Canvas { context, _ in
        guard !points.isEmpty else { return }
        let radius: CGFloat = points.count > 8_000 ? 1 : 2.2
        for (index, point) in points.enumerated() {
          let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
          let color: Color = index == 0 ? .green : (index == points.count - 1 ? .red : .accentColor)
          context.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.76)))
        }
      }
      .overlay(alignment: .bottomLeading) {
        HStack(spacing: 12) {
          Label("First", systemImage: "circle.fill").foregroundStyle(.green)
          Label("Fixes", systemImage: "circle.fill").foregroundStyle(.tint)
          Label("Last", systemImage: "circle.fill").foregroundStyle(.red)
        }
        .font(.caption2)
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
        .padding(8)
      }
      .overlay {
        RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary, lineWidth: 1)
      }
    }
  }

  private func projectedPoints(in size: CGSize) -> [CGPoint] {
    guard !fixes.isEmpty, size.width > 0, size.height > 0 else { return [] }
    let meanLatitude = fixes.reduce(0.0) { $0 + $1.latitude } / Double(fixes.count)
    let longitudeScale = max(abs(cos(meanLatitude * .pi / 180)), 0.05)
    let raw = fixes.map { CGPoint(x: $0.longitude * longitudeScale, y: $0.latitude) }
    guard let minX = raw.map(\.x).min(), let maxX = raw.map(\.x).max(),
          let minY = raw.map(\.y).min(), let maxY = raw.map(\.y).max() else { return [] }
    let xSpan = max(maxX - minX, 0.00001)
    let ySpan = max(maxY - minY, 0.00001)
    let inset: CGFloat = 24
    let available = CGSize(width: max(1, size.width - inset * 2), height: max(1, size.height - inset * 2))
    let scale = min(available.width / xSpan, available.height / ySpan)
    let drawnWidth = xSpan * scale
    let drawnHeight = ySpan * scale
    let offsetX = (size.width - drawnWidth) / 2
    let offsetY = (size.height - drawnHeight) / 2
    return raw.map { point in
      CGPoint(x: offsetX + (point.x - minX) * scale,
              y: size.height - offsetY - (point.y - minY) * scale)
    }
  }
}
