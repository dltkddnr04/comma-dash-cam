import AppKit
import SwiftUI

struct WorkbenchJobsView: View {
  @ObservedObject var exports = OfflineExportJobManager.shared
  let activeImport: String?
  @State private var isPresented = false

  var body: some View {
    Button { isPresented.toggle() } label: {
      Label("Background Jobs", systemImage: activeImport != nil || exports.isRunning
        ? "clock.arrow.circlepath" : "clock")
    }
    .popover(isPresented: $isPresented, arrowEdge: .bottom) {
      VStack(alignment: .leading, spacing: 12) {
        Text("Background Jobs").font(.headline)
        if let activeImport {
          HStack {
            ProgressView().controlSize(.small)
            Text(activeImport)
          }
        }
        exportStatus
        if activeImport == nil && exports.state == .idle {
          Text("No active jobs").foregroundStyle(.secondary)
        }
      }
      .padding(14)
      .frame(width: 300, alignment: .leading)
    }
  }

  @ViewBuilder
  private var exportStatus: some View {
    switch exports.state {
    case .idle:
      EmptyView()
    case .running:
      VStack(alignment: .leading, spacing: 8) {
        Text(exports.activeSourceName ?? "Video export").lineLimit(1)
        if let progress = exports.progress {
          ProgressView(value: progress.fractionCompleted)
          Text("\(progress.framesWritten.formatted()) frames encoded").font(.caption)
        } else {
          ProgressView().controlSize(.small)
        }
        Button("Cancel Export", role: .destructive) { exports.cancel() }
      }
    case .completed(let url):
      Text(url.lastPathComponent).lineLimit(1)
      HStack {
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Button("Dismiss") { exports.dismissResult() }
      }
    case .cancelled:
      Label("Export canceled", systemImage: "xmark.circle")
      Button("Dismiss") { exports.dismissResult() }
    case .failed(let message):
      Label("Export failed", systemImage: "exclamationmark.triangle")
      Text(message).font(.caption).textSelection(.enabled)
      Button("Dismiss") { exports.dismissResult() }
    }
  }
}
