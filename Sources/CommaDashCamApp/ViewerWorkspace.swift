import AppKit
import CommaDashCamCore
import SwiftUI

/// Route viewer with a saved, editable content canvas. App chrome remains owned by the
/// containing workspace; this view only renders and edits the exported canvas contents.
struct ViewerWorkspace: View {
  let route: CanonicalRoute?
  let libraryRoot: URL?
  let selectedCamera: FileObservation?
  let isActive: Bool
  let isContentFocused: Bool
  let routeCoverage: RouteTimelineCoverage?

  @State private var playback = CameraPlaybackState()
  @State private var document = LayoutDocument(canvas: LayoutCanvas(width: 1920, height: 1080))
  @State private var selectedPanelID: LayoutPanelID?
  @State private var cameraID: String?
  @State private var isEditing = false
  @State private var presetName = "Custom"
  @AppStorage("workbench.viewerInspectorVisible") private var showingInspector = true
  @State private var dragOrigin: NormalizedRect?
  @State private var dragUndoDocument: LayoutDocument?
  @State private var undoStack: [LayoutDocument] = []
  @State private var redoStack: [LayoutDocument] = []
  @State private var isImportingLayout = false
  @State private var isExportingLayout = false
  @State private var isExportingVideo = false
  @FocusState private var canvasFocused: Bool

  private let maximumUndoDepth = 100

  init(
    route: CanonicalRoute?,
    libraryRoot: URL?,
    selectedCamera: FileObservation? = nil,
    isActive: Bool = true,
    isContentFocused: Bool = false,
    routeCoverage: RouteTimelineCoverage? = nil
  ) {
    self.route = route
    self.libraryRoot = libraryRoot
    self.selectedCamera = selectedCamera
    self.isActive = isActive
    self.isContentFocused = isContentFocused
    self.routeCoverage = routeCoverage
  }

  private var cameraFiles: [FileObservation] {
    (route?.segments.flatMap(\.files) ?? []).filter {
      [.roadCamera, .wideCamera, .driverCamera, .qcamera].contains($0.kind)
    }
  }

  private var activeCamera: FileObservation? {
    let savedStream = document.panels.first { $0.kind == .camera }?.cameraStreamID
    return cameraFiles.first(where: { $0.id == cameraID })
      ?? selectedCamera
      ?? cameraFiles.first { "\($0.kind.rawValue):\($0.id)" == savedStream }
      ?? cameraFiles.first { $0.archiveMemberPath == nil && $0.kind == .qcamera }
      ?? cameraFiles.first
  }

  private var activeCameraSegment: RouteSegment? {
    guard let activeCamera else { return nil }
    return route?.segments.first { segment in segment.files.contains(where: { $0.id == activeCamera.id }) }
  }

  private var activeCameraLog: FileObservation? {
    guard let activeCameraSegment else { return nil }
    let logs = activeCameraSegment.files.filter { $0.kind == .rlog || $0.kind == .qlog }
    let preferred = logs.filter { $0.kind == .rlog }
    return (preferred.isEmpty ? logs.filter { $0.kind == .qlog } : preferred)
      .sorted { $0.filename < $1.filename }
      .first
  }

  private func localURL(for file: FileObservation) -> URL? {
    guard file.archiveMemberPath == nil else { return nil }
    if let relative = file.libraryRelativePath {
      return libraryRoot?.appendingPathComponent(relative)
    }
    return file.sourceURL
  }

  private var selectedPanel: LayoutPanel? {
    document.panels.first(where: { $0.id == selectedPanelID })
  }

  private var exportSourceURL: URL? {
    guard let activeCamera, activeCamera.archiveMemberPath == nil else { return nil }
    if let relativePath = activeCamera.libraryRelativePath {
      guard let libraryRoot else { return nil }
      return libraryRoot.appendingPathComponent(relativePath)
    }
    return activeCamera.sourceURL
  }

  var body: some View {
    HStack(spacing: 0) {
      VStack(spacing: 0) {
        canvasToolbar
        Divider()
        CanvasViewport(
          aspectRatio: document.canvas.aspectRatio,
          documentSize: CGSize(width: document.canvas.width, height: document.canvas.height)
        ) { canvasSize in
          canvasStage(size: canvasSize)
            .background(canvasBackground)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay {
              RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        }
        LocalMediaTransport(playback: playback)
        if let activeCamera, activeCamera.kind == .qcamera,
           let segment = activeCameraSegment, let log = activeCameraLog {
          ViewerSegmentClock(
            cameraFile: activeCamera,
            logFile: log,
            segmentID: segment.id,
            segmentNumber: segment.sourceSegmentKey.flatMap(Int32.init),
            videoURL: exportSourceURL,
            logURL: localURL(for: log),
            routeCoverage: routeCoverage,
            playback: playback
          )
        }
      }

      if showingInspector && !isContentFocused {
        Divider()
        inspector
          .frame(width: 270)
          .background(.regularMaterial)
      }
    }
    .background(Color(nsColor: .windowBackgroundColor))
    .task(id: route?.id.description) { loadDocumentForCurrentRoute() }
    .fileImporter(isPresented: $isImportingLayout, allowedContentTypes: [.json]) { result in
      do {
        let url = try result.get()
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer { if didStartAccess { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 4 * 1024 * 1024 else {
          throw CocoaError(.fileReadTooLarge)
        }
        replaceDocument(with: try LayoutDocument.load(from: Data(contentsOf: url)))
        presetName = "Custom"
      } catch {
        NSSound.beep()
      }
    }
    .fileExporter(
      isPresented: $isExportingLayout,
      document: WorkbenchLayoutFile(layout: document),
      contentType: .json,
      defaultFilename: "Comma Dash Cam Layout"
    ) { _ in }
    .sheet(isPresented: $isExportingVideo) {
      ExportWorkspaceSheet(
        sourceURL: exportSourceURL,
        cameraStreamID: activeCamera.map { "\($0.kind.rawValue):\($0.id)" },
        document: document,
        routeTitle: route?.sourceRouteKey ?? "Route",
        initialDuration: playback.mediaDurationSeconds
      )
    }
    .onChange(of: document) { _, _ in persistDocument() }
    .onChange(of: selectedCamera?.id) { _, _ in
      if let selectedCamera { cameraID = selectedCamera.id }
    }
    .onChange(of: isActive) { _, active in
      // The transport remains mounted and retains decoder state while this workspace is hidden.
      // Its `isActive` input pauses playback without resetting the player.
      if !active { selectedPanelID = nil }
    }
  }

  private var canvasToolbar: some View {
    HStack(spacing: 10) {
      Picker("Layout", selection: Binding(
        get: { presetName },
        set: { applyPreset(named: $0) }
      )) {
        Text("Custom").tag("Custom")
        Divider()
        Text("Blank Canvas").tag("Blank Canvas")
        Text("Front Camera").tag("Front Camera")
        Text("Driving Overview").tag("Driving Overview")
        Text("Portrait Video").tag("Portrait Video")
      }
      .labelsHidden()
      .frame(width: 180)
      .help("Choose a starting layout. You can edit every panel afterward.")

      Menu {
        Button("Camera Panel", systemImage: "video") { addCameraPanel() }
          .disabled(activeCamera == nil)
        Button("Text Overlay", systemImage: "textformat") { addTextPanel() }
      } label: {
        Label("Add Content", systemImage: "plus")
      }
      .menuStyle(.borderlessButton)

      Menu {
        Button("Undo", systemImage: "arrow.uturn.backward", action: undo)
          .keyboardShortcut("z", modifiers: [.command])
          .disabled(undoStack.isEmpty)
        Button("Redo", systemImage: "arrow.uturn.forward", action: redo)
          .keyboardShortcut("z", modifiers: [.command, .shift])
          .disabled(redoStack.isEmpty)
        Divider()
        Button("Duplicate Panel", systemImage: "plus.square.on.square", action: duplicateSelectedPanel)
          .disabled(!isEditing || selectedPanel == nil)
        Button("Delete Panel", systemImage: "trash", action: removeSelectedPanel)
          .disabled(!isEditing || selectedPanel == nil)
        Divider()
        Button("Import Layout…", systemImage: "square.and.arrow.down") { isImportingLayout = true }
        Button("Export Layout…", systemImage: "square.and.arrow.up") { isExportingLayout = true }
      } label: {
        Label("Layout Actions", systemImage: "ellipsis.circle")
      }
      .menuStyle(.borderlessButton)

      if !cameraFiles.isEmpty {
        Menu {
          ForEach(cameraFiles) { file in
            Button {
              cameraID = file.id
              ensureCameraPanel()
            } label: {
              if file.id == activeCamera?.id {
                Label(cameraLabel(file), systemImage: "checkmark")
              } else {
                Text(cameraLabel(file))
              }
            }
          }
        } label: {
          Label(activeCamera.map(cameraLabel) ?? "Choose Camera", systemImage: "camera")
            .lineLimit(1)
        }
        .help("Choose the local camera asset used by camera panels")
      }

      Spacer(minLength: 12)
      if let route {
        Label(route.sourceRouteKey, systemImage: "point.3.connected.trianglepath.dotted")
          .font(.callout)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      } else {
        Text("No Route Selected")
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      Button {
        isEditing.toggle()
        if isEditing { showingInspector = true }
        canvasFocused = isEditing
        if !isEditing { selectedPanelID = nil }
      } label: {
        Label(isEditing ? "Done" : "Edit Layout", systemImage: isEditing ? "checkmark" : "rectangle.dashed")
      }
      .keyboardShortcut("e", modifiers: [.command, .shift])
      .help(isEditing ? "Finish editing the canvas" : "Edit panel positions and content")

      Button {
        isExportingVideo = true
      } label: {
        Label("Export Video…", systemImage: "square.and.arrow.up.video")
      }
      .disabled(exportSourceURL == nil)
      .help("Render the current content canvas as a video")

      Button {
        showingInspector.toggle()
      } label: {
        Image(systemName: "sidebar.right")
      }
      .buttonStyle(.borderless)
      .disabled(isEditing || isContentFocused)
      .help(showingInspector ? "Hide Inspector" : "Show Inspector")
    }
    .padding(.horizontal, 14)
    .frame(height: 44)
    .background(.bar)
  }

  private func canvasStage(size: CGSize) -> some View {
    ZStack(alignment: .topLeading) {
      ForEach(visiblePanels(for: size)) { item in
        let panel = item.panel
        let frame = CGRect(
          x: item.pixelRect.x,
          y: item.pixelRect.y,
          width: item.pixelRect.width,
          height: item.pixelRect.height
        )
        panelContent(panel)
          .frame(width: frame.width, height: frame.height)
          .position(x: frame.midX, y: frame.midY)
          .overlay {
            if isEditing && panel.id == selectedPanelID {
              Rectangle().strokeBorder(Color.accentColor, lineWidth: 2)
                .overlay(alignment: .bottomTrailing) {
                  Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(Color.accentColor)
                    .offset(x: 1, y: 1)
                }
            } else if isEditing {
              Rectangle().strokeBorder(.white.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
          }
          .contentShape(Rectangle())
          .onTapGesture { if isEditing { selectedPanelID = panel.id; canvasFocused = true } }
          .gesture(dragGesture(for: panel, canvasSize: size), including: isEditing && panel.isLocked != true ? .all : .none)
          .accessibilityElement(children: .contain)
          .accessibilityLabel(panel.kind == .camera ? "Camera panel" : "Text overlay")
      }
      if document.panels.isEmpty {
        ContentUnavailableView {
          Label("Empty Canvas", systemImage: "rectangle.dashed")
        } description: {
          Text("Add a camera panel or text overlay to start a layout.")
        } actions: {
          Button("Add Camera") { addCameraPanel() }
            .disabled(activeCamera == nil)
        }
        .frame(width: size.width, height: size.height)
      }
    }
    .frame(width: size.width, height: size.height)
    .clipped()
    .focusable(isEditing)
    .focused($canvasFocused)
    .onKeyPress(keys: [.leftArrow], phases: [.down, .repeat]) { press in moveSelectedPanel(dx: -keyboardMoveDistance(for: press), dy: 0); return .handled }
    .onKeyPress(keys: [.rightArrow], phases: [.down, .repeat]) { press in moveSelectedPanel(dx: keyboardMoveDistance(for: press), dy: 0); return .handled }
    .onKeyPress(keys: [.upArrow], phases: [.down, .repeat]) { press in moveSelectedPanel(dx: 0, dy: -keyboardMoveDistance(for: press)); return .handled }
    .onKeyPress(keys: [.downArrow], phases: [.down, .repeat]) { press in moveSelectedPanel(dx: 0, dy: keyboardMoveDistance(for: press)); return .handled }
    .onKeyPress(.delete) { removeSelectedPanel(); return .handled }
    .onKeyPress(characters: .alphanumerics) { press in
      guard press.characters.lowercased() == "d", press.modifiers.contains(.command) else { return .ignored }
      duplicateSelectedPanel()
      return .handled
    }
  }

  private func keyboardMoveDistance(for press: KeyPress) -> Double {
    press.modifiers.contains(.shift) ? 0.025 : 0.005
  }

  @ViewBuilder
  private func panelContent(_ panel: LayoutPanel) -> some View {
    switch panel.kind {
    case .camera:
      if document.panels.first(where: { $0.kind == .camera })?.id != panel.id {
        ContentUnavailableView("Additional Camera Unavailable", systemImage: "video.slash")
      } else if let activeCamera {
        LocalRouteMediaSurface(
          file: activeCamera, libraryRoot: libraryRoot, isActive: isActive, playback: playback
        )
        .background(.black)
      } else {
        ContentUnavailableView("No Camera Asset", systemImage: "video.slash", description: Text("Import a Route with a supported camera file."))
          .background(.black)
          .foregroundStyle(.white)
      }
    case .text:
      CanvasTextPanel(
        text: panel.text ?? "",
        width: max(1, Int((panel.frame.width * Double(document.canvas.width)).rounded(.up))),
        height: max(1, Int((panel.frame.height * Double(document.canvas.height)).rounded(.up)))
      )
    }
  }

  private var inspector: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text(selectedPanel == nil ? "Canvas" : "Inspector")
          .font(.headline)
        Spacer()
        if selectedPanel != nil {
          Button(role: .destructive) { removeSelectedPanel() } label: {
            Image(systemName: "trash")
          }
          .buttonStyle(.borderless)
          .help("Remove selected content")
        }
      }
      .padding(14)
      Divider()
      Form {
        if let selectedPanel {
          Section("Object") {
            LabeledContent("Type", value: selectedPanel.kind == .camera ? "Camera" : "Text")
            if selectedPanel.kind == .text {
              TextField("Text", text: panelTextBinding(selectedPanel.id), axis: .vertical)
                .lineLimit(3...6)
            } else {
              Picker("Camera", selection: Binding(
                get: { activeCamera?.id ?? "" },
                set: { cameraID = $0; ensureCameraPanel() }
              )) {
                ForEach(cameraFiles) { file in Text(cameraLabel(file)).tag(file.id) }
              }
              .disabled(cameraFiles.isEmpty)
            }
          }
          Section("Position") {
            numberField("X", value: panelNumberBinding(selectedPanel.id, keyPath: \.x), suffix: "%")
            numberField("Y", value: panelNumberBinding(selectedPanel.id, keyPath: \.y), suffix: "%")
            numberField("Width", value: panelNumberBinding(selectedPanel.id, keyPath: \.width), suffix: "%")
            numberField("Height", value: panelNumberBinding(selectedPanel.id, keyPath: \.height), suffix: "%")
          }
          .disabled(selectedPanel.isLocked == true)
        } else {
          Section("Output Canvas") {
            Picker("Aspect", selection: Binding(
              get: { aspectPreset },
              set: { setAspectPreset($0) }
            )) {
              Text("16:9").tag("16:9")
              Text("4:3").tag("4:3")
              Text("9:16").tag("9:16")
              Text("1:1").tag("1:1")
            }
            LabeledContent("Resolution", value: "\(document.canvas.width) × \(document.canvas.height)")
          }
        }
        if isEditing {
          layersSection
        }
      }
      .formStyle(.grouped)
    }
  }

  private var layersSection: some View {
    Section("Layers") {
      if document.panels.isEmpty {
        Text("No objects").foregroundStyle(.secondary)
      } else {
        ForEach(layerOrder) { panel in
          let isSelected = panel.id == selectedPanelID
          HStack(spacing: 6) {
            Button {
              selectedPanelID = panel.id
              canvasFocused = true
            } label: {
              Label(panel.kind == .camera ? "Camera · \(activeCamera.map(cameraLabel) ?? "unavailable")" : (panel.text ?? "Text"), systemImage: panel.kind == .camera ? "video" : "textformat")
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(panel.isHidden == true ? .secondary : .primary)

            Button { togglePanelHidden(panel.id) } label: {
              Image(systemName: panel.isHidden == true ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .help(panel.isHidden == true ? "Show layer" : "Hide layer")

            Button { togglePanelLocked(panel.id) } label: {
              Image(systemName: panel.isLocked == true ? "lock.fill" : "lock.open")
            }
            .buttonStyle(.borderless)
            .help(panel.isLocked == true ? "Unlock layer" : "Lock layer")

            if isSelected {
              Button { moveSelectedLayer(by: 1) } label: {
                Image(systemName: "square.2.layers.3d.top.filled")
              }
              .buttonStyle(.borderless)
              .help("Raise layer")
              .disabled(!canMoveSelectedLayer(by: 1))

              Button { moveSelectedLayer(by: -1) } label: {
                Image(systemName: "square.2.layers.3d")
              }
              .buttonStyle(.borderless)
              .help("Lower layer")
              .disabled(!canMoveSelectedLayer(by: -1))
            }
          }
          .padding(.vertical, 2)
          .background(isSelected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 4))
          .contextMenu {
            Button(panel.isHidden == true ? "Show" : "Hide", systemImage: panel.isHidden == true ? "eye" : "eye.slash") {
              togglePanelHidden(panel.id)
            }
            Button(panel.isLocked == true ? "Unlock" : "Lock", systemImage: panel.isLocked == true ? "lock.open" : "lock") {
              togglePanelLocked(panel.id)
            }
            Divider()
            Button("Raise Layer", systemImage: "square.2.layers.3d.top.filled") { selectAndMoveLayer(panel.id, by: 1) }
              .disabled(!canMoveLayer(panel.id, by: 1))
            Button("Lower Layer", systemImage: "square.2.layers.3d") { selectAndMoveLayer(panel.id, by: -1) }
              .disabled(!canMoveLayer(panel.id, by: -1))
          }
        }
      }
    }
  }

  private var layerOrder: [LayoutPanel] {
    document.panels.sorted { $0.zIndex == $1.zIndex ? $0.id.description < $1.id.description : $0.zIndex > $1.zIndex }
  }

  private func canMoveSelectedLayer(by direction: Int) -> Bool {
    guard let selectedPanelID else { return false }
    return canMoveLayer(selectedPanelID, by: direction)
  }

  private func canMoveLayer(_ id: LayoutPanelID, by direction: Int) -> Bool {
    guard let index = layerOrder.firstIndex(where: { $0.id == id }) else { return false }
    return direction > 0 ? index > 0 : index < layerOrder.count - 1
  }

  private func selectAndMoveLayer(_ id: LayoutPanelID, by direction: Int) {
    selectedPanelID = id
    moveLayer(id, by: direction)
  }

  private func moveSelectedLayer(by direction: Int) {
    guard let selectedPanelID else { return }
    moveLayer(selectedPanelID, by: direction)
  }

  private func moveLayer(_ id: LayoutPanelID, by direction: Int) {
    let ordered = layerOrder
    guard let index = ordered.firstIndex(where: { $0.id == id }) else { return }
    let neighborIndex = index + (direction > 0 ? -1 : 1)
    guard ordered.indices.contains(neighborIndex) else { return }
    let raisedOrder = ordered.enumerated().sorted { lhs, rhs in
      let lhsIndex = lhs.offset == index ? neighborIndex : (lhs.offset == neighborIndex ? index : lhs.offset)
      let rhsIndex = rhs.offset == index ? neighborIndex : (rhs.offset == neighborIndex ? index : rhs.offset)
      return lhsIndex < rhsIndex
    }.map(\.element)
    performLayoutEdit {
      let zByID = Dictionary(uniqueKeysWithValues: raisedOrder.reversed().enumerated().map { ($0.element.id, $0.offset) })
      for index in document.panels.indices {
        if let zIndex = zByID[document.panels[index].id] { document.panels[index].zIndex = zIndex }
      }
    }
  }

  private func togglePanelHidden(_ id: LayoutPanelID) {
    performLayoutEdit {
      guard let index = document.panels.firstIndex(where: { $0.id == id }) else { return }
      document.panels[index].isHidden = document.panels[index].isHidden != true
    }
  }

  private func togglePanelLocked(_ id: LayoutPanelID) {
    performLayoutEdit {
      guard let index = document.panels.firstIndex(where: { $0.id == id }) else { return }
      document.panels[index].isLocked = document.panels[index].isLocked != true
    }
  }

  private var aspectPreset: String {
    let ratio = document.canvas.aspectRatio
    if abs(ratio - 16.0 / 9.0) < 0.02 { return "16:9" }
    if abs(ratio - 4.0 / 3.0) < 0.02 { return "4:3" }
    if abs(ratio - 9.0 / 16.0) < 0.02 { return "9:16" }
    if abs(ratio - 1) < 0.02 { return "1:1" }
    return "Custom"
  }

  private var canvasBackground: Color { Color(red: 0.035, green: 0.045, blue: 0.055) }

  private func visiblePanels(for size: CGSize) -> [LayoutScenePanel] {
    guard let scene = try? LayoutSceneSnapshot(
      document: document,
      canvasPixelSize: CanvasPixelSize(width: Double(size.width), height: Double(size.height))
    ) else { return [] }
    return scene.visiblePanels
  }

  private func dragGesture(for panel: LayoutPanel, canvasSize: CGSize) -> some Gesture {
    DragGesture(minimumDistance: 2)
      .onChanged { value in
        selectedPanelID = panel.id
        guard canvasSize.width > 0, canvasSize.height > 0 else { return }
        if dragOrigin == nil {
          dragOrigin = panel.frame
          dragUndoDocument = document
        }
        guard let origin = dragOrigin else { return }
        updateFrameWithoutUndo(panel.id) { frame in
          frame.x = min(max(0, origin.x + value.translation.width / canvasSize.width), 1 - frame.width)
          frame.y = min(max(0, origin.y + value.translation.height / canvasSize.height), 1 - frame.height)
        }
      }
      .onEnded { _ in
        if let dragUndoDocument, dragUndoDocument != document { registerUndo(dragUndoDocument) }
        dragOrigin = nil
        dragUndoDocument = nil
      }
  }

  private func addCameraPanel() {
    guard let activeCamera, !document.panels.contains(where: { $0.kind == .camera }) else { return }
    if cameraID == nil { cameraID = activeCamera.id }
    appendPanel(LayoutPanel(zIndex: nextZIndex, frame: NormalizedRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84), cameraStreamID: cameraStreamID))
  }

  private var cameraStreamID: String {
    activeCamera.map { "\($0.kind.rawValue):\($0.id)" } ?? "camera:unavailable"
  }

  private func addTextPanel() {
    appendPanel(LayoutPanel(zIndex: nextZIndex, frame: NormalizedRect(x: 0.62, y: 0.07, width: 0.32, height: 0.13), text: "Add a title"))
  }

  private var nextZIndex: Int {
    guard let maximum = document.panels.map(\.zIndex).max() else { return 0 }
    return maximum == Int.max ? document.panels.count : maximum + 1
  }

  private func appendPanel(_ panel: LayoutPanel) {
    performLayoutEdit {
      if document.panels.contains(where: { $0.zIndex == Int.max }) {
        document.panels = layerOrder.reversed().enumerated().map { index, existing in
          var normalized = existing
          normalized.zIndex = index
          return normalized
        }
      }
      var appended = panel
      appended.zIndex = nextZIndex
      document.panels.append(appended)
    }
    selectedPanelID = document.panels.last?.id
    isEditing = true
    canvasFocused = true
  }

  private func ensureCameraPanel() {
    if !document.panels.contains(where: { $0.kind == .camera }) { addCameraPanel() }
    else { performLayoutEdit { document.panels = document.panels.map { panel in
        guard panel.kind == .camera else { return panel }
        var updated = panel
        updated.cameraStreamID = cameraStreamID
        return updated
      } }
    }
  }

  private func removeSelectedPanel() {
    guard let selectedPanelID else { return }
    performLayoutEdit { document.panels.removeAll { $0.id == selectedPanelID } }
    self.selectedPanelID = nil
  }

  private func duplicateSelectedPanel() {
    guard let panel = selectedPanel else { return }
    var duplicate = panel
    duplicate.id = LayoutPanelID()
    duplicate.frame.x = min(1 - duplicate.frame.width, duplicate.frame.x + 0.02)
    duplicate.frame.y = min(1 - duplicate.frame.height, duplicate.frame.y + 0.02)
    appendPanel(duplicate)
    canvasFocused = true
  }

  private func moveSelectedPanel(dx: Double, dy: Double) {
    guard isEditing, let selectedPanelID, selectedPanel?.isLocked != true else { return }
    performLayoutEdit {
      guard let index = document.panels.firstIndex(where: { $0.id == selectedPanelID }) else { return }
      document.panels[index].frame.x = min(max(0, document.panels[index].frame.x + dx), 1 - document.panels[index].frame.width)
      document.panels[index].frame.y = min(max(0, document.panels[index].frame.y + dy), 1 - document.panels[index].frame.height)
    }
  }

  private func performLayoutEdit(_ edit: () -> Void) {
    let previous = document
    edit()
    if previous != document { registerUndo(previous) }
  }

  private func registerUndo(_ previous: LayoutDocument) {
    undoStack.append(previous)
    if undoStack.count > maximumUndoDepth { undoStack.removeFirst(undoStack.count - maximumUndoDepth) }
    redoStack.removeAll(keepingCapacity: true)
  }

  private func undo() {
    guard let previous = undoStack.popLast() else { return }
    redoStack.append(document)
    document = previous
    selectedPanelID = selectedPanelID.flatMap { id in document.panels.contains(where: { $0.id == id }) ? id : nil }
  }

  private func redo() {
    guard let next = redoStack.popLast() else { return }
    undoStack.append(document)
    document = next
    selectedPanelID = selectedPanelID.flatMap { id in document.panels.contains(where: { $0.id == id }) ? id : nil }
  }

  private func replaceDocument(with replacement: LayoutDocument) {
    performLayoutEdit { document = replacement }
    selectedPanelID = nil
    isEditing = false
  }

  private func updateFrame(_ id: LayoutPanelID, _ mutation: (inout NormalizedRect) -> Void) {
    performLayoutEdit { updateFrameWithoutUndo(id, mutation) }
  }

  private func updateFrameWithoutUndo(_ id: LayoutPanelID, _ mutation: (inout NormalizedRect) -> Void) {
    guard let index = document.panels.firstIndex(where: { $0.id == id }), document.panels[index].isLocked != true else { return }
    mutation(&document.panels[index].frame)
  }

  private func panelTextBinding(_ id: LayoutPanelID) -> Binding<String> {
    Binding(
      get: { document.panels.first(where: { $0.id == id })?.text ?? "" },
      set: { value in
        guard let index = document.panels.firstIndex(where: { $0.id == id }) else { return }
        let nextValue = String(value.prefix(10_000))
        guard document.panels[index].text != nextValue else { return }
        let previous = document
        document.panels[index].text = nextValue
        registerUndo(previous)
      }
    )
  }

  private func panelNumberBinding(_ id: LayoutPanelID, keyPath: WritableKeyPath<NormalizedRect, Double>) -> Binding<Double> {
    Binding(
      get: { document.panels.first(where: { $0.id == id }).map { $0.frame[keyPath: keyPath] * 100 } ?? 0 },
      set: { percent in
        guard let index = document.panels.firstIndex(where: { $0.id == id }), document.panels[index].isLocked != true, percent.isFinite else { return }
        let previous = document
        var frame = document.panels[index].frame
        let normalized = max(0.01, percent / 100)
        frame[keyPath: keyPath] = normalized
        frame.x = min(frame.x, 1 - frame.width)
        frame.y = min(frame.y, 1 - frame.height)
        frame.width = min(frame.width, 1 - frame.x)
        frame.height = min(frame.height, 1 - frame.y)
        document.panels[index].frame = frame
        if previous != document { registerUndo(previous) }
      }
    )
  }

  private func numberField(_ title: String, value: Binding<Double>, suffix: String) -> some View {
    HStack {
      Text(title)
      Spacer()
      TextField(title, value: value, format: .number.precision(.fractionLength(1)))
        .textFieldStyle(.roundedBorder)
        .frame(width: 78)
        .multilineTextAlignment(.trailing)
      Text(suffix).foregroundStyle(.secondary)
    }
  }

  private func setAspectPreset(_ value: String) {
    let previous = document
    switch value {
    case "16:9": document.canvas = LayoutCanvas(width: 1920, height: 1080)
    case "4:3": document.canvas = LayoutCanvas(width: 1440, height: 1080)
    case "9:16": document.canvas = LayoutCanvas(width: 1080, height: 1920)
    case "1:1": document.canvas = LayoutCanvas(width: 1080, height: 1080)
    default: break
    }
    if previous != document { registerUndo(previous) }
  }

  private func applyPreset(named name: String) {
    let camera = LayoutPanel(zIndex: 0, frame: .fullCanvas, cameraStreamID: cameraStreamID)
    switch name {
    case "Blank Canvas":
      replaceDocument(with: LayoutDocument(canvas: LayoutCanvas(width: 1920, height: 1080)))
    case "Front Camera":
      replaceDocument(with: LayoutDocument(canvas: LayoutCanvas(width: 1920, height: 1080), panels: [camera]))
    case "Driving Overview":
      let panels = [
        LayoutPanel(zIndex: 0, frame: .fullCanvas, cameraStreamID: cameraStreamID),
        LayoutPanel(zIndex: 1, frame: NormalizedRect(x: 0.68, y: 0.06, width: 0.27, height: 0.16), text: "Driving Overview")
      ]
      replaceDocument(with: LayoutDocument(canvas: LayoutCanvas(width: 1920, height: 1080), panels: panels))
    case "Portrait Video":
      replaceDocument(with: LayoutDocument(canvas: LayoutCanvas(width: 1080, height: 1920), panels: [
        LayoutPanel(zIndex: 0, frame: NormalizedRect(x: 0.04, y: 0.12, width: 0.92, height: 0.72), cameraStreamID: cameraStreamID),
        LayoutPanel(zIndex: 1, frame: NormalizedRect(x: 0.07, y: 0.03, width: 0.86, height: 0.07), text: "Route")
      ]))
    default: break
    }
    selectedPanelID = nil
    isEditing = false
    presetName = name
  }

  private func loadDocumentForCurrentRoute() {
    let key = persistenceKey
    if let data = UserDefaults.standard.data(forKey: key),
       let loaded = try? LayoutDocument.load(from: data) {
      document = loaded
    } else {
      document = LayoutDocument(canvas: LayoutCanvas(width: 1920, height: 1080), panels: [])
    }
    cameraID = selectedCamera?.id
    selectedPanelID = nil
    undoStack.removeAll()
    redoStack.removeAll()
  }

  private func persistDocument() {
    guard let data = try? document.encoded() else { return }
    UserDefaults.standard.set(data, forKey: persistenceKey)
  }

  private var persistenceKey: String {
    "CommaDashCam.Viewer.Layout.\(route?.id.description ?? "unselected")"
  }

  private func cameraLabel(_ file: FileObservation) -> String {
    let stream: String
    switch file.kind {
    case .roadCamera: stream = "Front"
    case .wideCamera: stream = "Wide"
    case .driverCamera: stream = "Driver"
    case .qcamera: stream = "QCamera"
    default: stream = "Camera"
    }
    return "\(stream) · \(file.filename)"
  }
}
