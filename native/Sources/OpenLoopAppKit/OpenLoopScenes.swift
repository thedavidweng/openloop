import AppKit
import OpenLoopCore
import SwiftUI
import os

public struct OpenLoopScenes: Scene {
  let model: WorkspaceModel
  let playback: PlaybackModel
  let delegate: OpenLoopAppDelegate
  let updater: AppUpdater

  public init(
    model: WorkspaceModel, playback: PlaybackModel, delegate: OpenLoopAppDelegate,
    updater: AppUpdater
  ) {
    self.model = model
    self.playback = playback
    self.delegate = delegate
    self.updater = updater
  }

  public var body: some Scene {
    Window("OpenLoop", id: "main") {
      RootView()
        .environment(model)
        .environment(playback)
        // Must cover the sidebar, Compose, Takes and inspector minimum widths;
        // a smaller window makes the split view overflow and clip both edges.
        .frame(minWidth: 1160, minHeight: 600)
        .task {
          delegate.model = model
          model.onTakeCompleted = { Notifications.takeCompleted($0) }
          Notifications.requestAuthorization()
          await model.connect()
        }
    }
    .defaultSize(width: 1240, height: 780)
    .commands { OpenLoopCommands(model: model, playback: playback, updater: updater) }

    SwiftUI.Settings {
      SettingsView()
        .environment(model)
        .environment(playback)
        .environment(updater)
    }
  }
}

struct RootView: View {
  @Environment(WorkspaceModel.self) private var model
  @Environment(PlaybackModel.self) private var playback
  @State private var historyFavoritesOnly = false

  var body: some View {
    @Bindable var model = model
    Group {
      if let failure = model.connectionError {
        ContentUnavailableView {
          Label("OpenLoop could not open its library", systemImage: "exclamationmark.triangle")
        } description: {
          Text(failure)
        } actions: {
          Button("Try Again") { Task { await model.connect() } }
        }
      } else if !model.isConnected {
        ProgressView("Opening library…")
      } else {
        NavigationSplitView {
          SidebarView()
            .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 320)
        } detail: {
          WorkspaceDetailView(historyFavoritesOnly: $historyFavoritesOnly)
        }
      }
    }
    .sheet(item: $model.setupConfigurationID.identified) { item in
      SetupSheet(configurationID: item.id)
    }
    .alert(
      "New Project", isPresented: $model.isCreatingProject,
      actions: { NewProjectPrompt() },
      message: { Text("Name the musical idea this Project collects.") }
    )
    .confirmationDialog(
      deletionTitle, isPresented: $model.pendingDeletion.isPresent, titleVisibility: .visible
    ) {
      Button("Delete", role: .destructive) {
        if let ids = model.pendingDeletion {
          playback.unload(unlessIn: Set(model.history.map(\.id)).subtracting(ids))
          Task { await model.deleteGenerations(ids: ids) }
        }
      }
    } message: {
      Text("This deletes the Takes and their files. This can't be undone.")
    }
    .errorAlert()
    .overlay(alignment: .bottom) { NoticeBanner() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    {
      _ in Task { await model.refreshQuietly() }
    }
    .task {
      // Another process (CLI or GUI) may change the shared library at any time.
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(8))
        await model.refreshQuietly()
      }
    }
    .onChange(of: model.history.map(\.id)) { _, ids in playback.unload(unlessIn: Set(ids)) }
  }

  private var deletionTitle: String {
    let count = model.pendingDeletion?.count ?? 0
    return count == 1 ? "Delete this Take?" : "Delete \(count) Takes?"
  }
}

private struct WorkspaceDetailView: View {
  @Environment(WorkspaceModel.self) private var model
  @Binding var historyFavoritesOnly: Bool

  var body: some View {
    detail
      .navigationTitle(title)
      .navigationSubtitle(subtitle)
      .inspector(isPresented: inspectorBinding) {
        WorkspaceInspector()
      }
      .toolbar {
        WorkspaceToolbar(historyFavoritesOnly: $historyFavoritesOnly)
      }
  }

  @ViewBuilder
  private var detail: some View {
    switch model.sidebar {
    case .history:
      HistoryView(favoritesOnly: $historyFavoritesOnly)
    case .unfiled:
      ProjectWorkspaceView(projectID: nil)
    case .project(let id):
      ProjectWorkspaceView(projectID: id).id(id)
    case nil:
      ContentUnavailableView(
        "Choose a Project", systemImage: "music.note.list",
        description: Text("Select a Project or History in the sidebar."))
    }
  }

  private var title: String {
    switch model.sidebar {
    case .history: "History"
    case .unfiled: model.projectName(nil) ?? "Unfiled Takes"
    case .project(let id): model.projectName(id) ?? "Project"
    case nil: "OpenLoop"
    }
  }

  private var subtitle: String {
    switch model.sidebar {
    case .history:
      return model.history.count == 1 ? "1 Take" : "\(model.history.count) Takes"
    case .unfiled, .project:
      let count = model.takes(projectID: model.sidebar?.projectID).count
      return count == 1 ? "1 Take" : "\(count) Takes"
    case nil: return ""
    }
  }

  private var inspectorBinding: Binding<Bool> {
    Binding(
      get: { model.showsInspector },
      set: { model.showsInspector = $0 })
  }
}

private struct WorkspaceInspector: View {
  @Environment(WorkspaceModel.self) private var model

  var body: some View {
    switch model.sidebar {
    case .history:
      HistoryInspector()
    case .unfiled, .project:
      TakeInspector()
    case nil:
      ContentUnavailableView("No Selection", systemImage: "sidebar.trailing")
    }
  }
}

private struct WorkspaceToolbar: ToolbarContent {
  @Environment(WorkspaceModel.self) private var model
  @Binding var historyFavoritesOnly: Bool

  @ToolbarContentBuilder
  var body: some ToolbarContent {
    if model.sidebar == .history {
      ToolbarItemGroup {
        Toggle("Favorites", systemImage: "star", isOn: $historyFavoritesOnly)
          .help("Show only favorites")
        Button("Export Selected…", systemImage: "square.and.arrow.up") {
          Task { await Platform.exportSelected(ids: model.historySelection, model: model) }
        }
        .disabled(model.historySelection.isEmpty)
        Button("Delete", systemImage: "trash") {
          model.pendingDeletion = model.historySelection
        }
        .disabled(model.historySelection.isEmpty)
        .help("Delete selected Takes and their files")
        Menu("More", systemImage: "ellipsis.circle") {
          Button("Clear All History…", role: .destructive) {
            model.pendingDeletion = Set(model.history.map(\.id))
          }
          .disabled(model.history.isEmpty)
        }
      }
    } else {
      ToolbarItem {
        Button("Inspector", systemImage: "sidebar.trailing") {
          model.showsInspector.toggle()
        }
        .help("Show or hide the Take inspector")
      }
    }
  }
}

private struct NewProjectPrompt: View {
  @Environment(WorkspaceModel.self) private var model
  @State private var name = ""
  var body: some View {
    TextField("Project name", text: $name)
    Button("Create") {
      let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
      name = ""
      if !value.isEmpty { Task { await model.createProject(name: value) } }
    }
    .keyboardShortcut(.defaultAction)
    Button("Cancel", role: .cancel) { name = "" }
  }
}

struct NoticeBanner: View {
  @Environment(WorkspaceModel.self) private var model
  var body: some View {
    if let notice = model.notice {
      HStack(spacing: 10) {
        Image(systemName: "info.circle")
        Text(notice).fixedSize(horizontal: false, vertical: true)
        Button("Dismiss", systemImage: "xmark") { model.notice = nil }
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 9)
      .background(.regularMaterial, in: .rect(cornerRadius: 10))
      .shadow(radius: 4, y: 1)
      .padding(.bottom, 64)
      .frame(maxWidth: 560)
      .transition(.move(edge: .bottom).combined(with: .opacity))
      .task(id: notice) {
        try? await Task.sleep(for: .seconds(8))
        if model.notice == notice { model.notice = nil }
      }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.isStaticText)
    }
  }
}

private let errorLog = Logger(subsystem: "com.openmusic.openloop", category: "error")

// Core errors are worded for the CLI and logs. A few name internal objects
// (Artifacts, leases, payloads); show those in plain words and keep the rest as is.
func userFacingErrorMessage(_ message: String) -> String {
  switch message {
  case "Engine returned missing or non-owned artifacts":
    return "The model finished without producing any audio. Try generating again."
  case "Missing native payload":
    return "OpenLoop couldn't read part of its library."
  case "Cannot open Generation Task lease":
    return "OpenLoop couldn't access its library folder to start generating."
  case "Another OpenLoop process is executing a Generation Task",
    "Another process is using the local Engine":
    return
      "Another copy of OpenLoop or the openloop command-line tool is generating. Wait for it to finish, then try again."
  case "A Generation Task is using one of these Takes":
    return "A generation in progress is using one of these Takes. Wait for the generation to finish, then try again."
  case "Export must not replace a Generation Record's Artifact":
    return "Choose a different location. Exporting there would overwrite a Take's original audio."
  default:
    break
  }
  for kind in ["generation", "take", "project", "profile", "task"]
  where message.hasPrefix("Unknown \(kind): ") {
    return "OpenLoop couldn't find that item in your library. It may have been deleted."
  }
  return message
}

// Shows Core/playback errors in whichever OpenLoop window is key.
private struct ErrorAlert: ViewModifier {
  @Environment(WorkspaceModel.self) private var model
  @Environment(PlaybackModel.self) private var playback
  @Environment(\.controlActiveState) private var activeState
  func body(content: Content) -> some View {
    let message = model.error ?? playback.error
    content.onChange(of: message) { _, raw in
      // Keep the original wording for debugging; the alert may show a plainer version.
      if let raw { errorLog.error("\(raw)") }
    }
    .alert(
      "Something went wrong",
      isPresented: Binding(
        get: { message != nil && activeState == .key },
        set: {
          if !$0 {
            model.error = nil
            playback.error = nil
          }
        })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(message.map(userFacingErrorMessage) ?? "")
    }
  }
}
extension View {
  func errorAlert() -> some View { modifier(ErrorAlert()) }
}

struct IdentifiedString: Identifiable {
  let id: String
}
// Exposed through Binding's dynamic member lookup, e.g. `$model.pendingDeletion.isPresent`.
extension Optional {
  var isPresent: Bool {
    get { self != nil }
    set { if !newValue { self = nil } }
  }
}
extension Optional where Wrapped == String {
  var identified: IdentifiedString? {
    get { map(IdentifiedString.init) }
    set { self = newValue?.id }
  }
}
