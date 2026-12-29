import SwiftUI
import WebKit

struct RecapSelection: Identifiable {
  let file: RecapFile
  let history: [RecapFile]
  var id: UUID { file.id }
}

struct PhoneRecapCard: View {
  @Environment(\.appearanceStyle) private var style
  let file: RecapFile
  let open: () -> Void

  var body: some View {
    Button(action: open) {
      HStack(spacing: 12) {
        Image(systemName: "gift.fill").font(.title2)
        Text(file.cardTitle).font(.headline).foregroundStyle(style.text.primary.color)
        Spacer()
        Image(systemName: "chevron.right").font(.footnote.bold())
      }
      .foregroundStyle(style.accents.primaryInk.color)
      .padding(16)
      .background(
        style.surfaces.card.color,
        in: RoundedRectangle(cornerRadius: CGFloat(style.radii.compactCard))
      )
      .overlay(
        RoundedRectangle(cornerRadius: CGFloat(style.radii.compactCard))
          .strokeBorder(style.borders.subtle.color, lineWidth: CGFloat(style.borders.width))
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("phone.openRecap")
  }
}

struct PhoneRecapView: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var controller: PhoneController
  let selection: RecapSelection
  @State private var selected: RecapFile?
  @State private var loaded: URL?
  @State private var failed = false
  @State private var attempt = 0
  @State private var export: Export?
  @State private var exportError = false

  private struct Export: Identifiable {
    let url: URL
    var id: URL { url }
  }

  var body: some View {
    let file = selected ?? selection.file
    NavigationStack {
      Group {
        if let loaded, loaded.deletingLastPathComponent().lastPathComponent == file.id.uuidString {
          RecapWebView(
            url: loaded, preview: controller.recapPreview,
            opened: { controller.markRecapOpened(file.id) },
            share: { export = Export(url: $0) }, failure: { exportError = true }
          )
          .id(loaded)
        } else if failed {
          ContentUnavailableView {
            Label("Recap unavailable", systemImage: "icloud.slash")
          } description: {
            Text("Check your iCloud connection and try again.")
          } actions: {
            Button("Try again") { attempt += 1 }.buttonStyle(.bordered)
          }
        } else {
          ProgressView("Opening recap…")
        }
      }
      .navigationTitle(file.cardTitle)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
        ToolbarItemGroup(placement: .primaryAction) {
          if selection.history.count > 1 {
            Menu {
              ForEach(selection.history) { item in
                Button(item.cardTitle) { selected = item }
              }
            } label: {
              Label("Recap history", systemImage: "clock.arrow.circlepath")
            }
          }
          if let loaded {
            ShareLink(item: loaded) { Label("Share HTML", systemImage: "square.and.arrow.up") }
          }
        }
      }
      .task(id: "\(file.id)-\(attempt)") {
        loaded = nil
        failed = false
        do {
          let url = try await controller.localRecap(file)
          if !Task.isCancelled { loaded = url }
        } catch {
          if !Task.isCancelled { failed = true }
        }
      }
      .sheet(item: $export) { item in
        RecapShareSheet(url: item.url)
      }
      .alert("Couldn’t export this recap", isPresented: $exportError) { Button("OK") {} }
    }
  }
}

private struct RecapShareSheet: UIViewControllerRepresentable {
  let url: URL
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [url], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// Keep one prepared document. The visible viewer owns it after handoff.
@MainActor final class RecapPreview {
  private var prepared: (url: URL, web: WKWebView, delegate: RecapWebView.Coordinator)?

  func clear() {
    prepared?.web.stopLoading()
    prepared = nil
  }

  func prepare(_ url: URL) {
    guard prepared?.url != url else { return }
    clear()
    let delegate = RecapWebView.Coordinator(url: url)
    prepared = (url, Self.load(url, delegate: delegate), delegate)
  }

  fileprivate func take(_ url: URL, delegate: RecapWebView.Coordinator) -> WKWebView {
    guard let ready = prepared, ready.url == url else { return Self.load(url, delegate: delegate) }
    prepared = nil
    ready.web.navigationDelegate = delegate
    if ready.delegate.finished {
      Task { @MainActor in delegate.opened() }
    } else if !ready.web.isLoading {
      ready.web.loadFileURL(url, allowingReadAccessTo: url)
    }
    return ready.web
  }

  private static func load(_ url: URL, delegate: RecapWebView.Coordinator) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = delegate
    web.loadFileURL(url, allowingReadAccessTo: url)
    return web
  }
}

private struct RecapWebView: UIViewRepresentable {
  let url: URL
  let preview: RecapPreview
  let opened: () -> Void
  let share: (URL) -> Void
  let failure: () -> Void

  func makeCoordinator() -> Coordinator { Coordinator(url: url, opened: opened, share: share, failure: failure) }

  func makeUIView(context: Context) -> WKWebView {
    preview.take(url, delegate: context.coordinator)
  }

  func updateUIView(_ web: WKWebView, context: Context) {}

  @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKDownloadDelegate {
    let url: URL
    let opened: () -> Void
    var finished = false
    let share: (URL) -> Void
    let failure: () -> Void
    var destinations = [ObjectIdentifier: URL]()
    init(url: URL, opened: @escaping () -> Void = {}, share: @escaping (URL) -> Void = { _ in }, failure: @escaping () -> Void = {}) {
      self.url = url
      self.opened = opened
      self.share = share
      self.failure = failure
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
      finished = true
      opened()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
      finished = false
      if webView.window != nil { webView.loadFileURL(url, allowingReadAccessTo: url) }
    }

    func webView(
      _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      guard let target = action.request.url else {
        decisionHandler(.cancel)
        return
      }
      if target == url {
        decisionHandler(.allow)
        return
      }
      if action.shouldPerformDownload && (target.scheme == "blob" || target.scheme == "data") {
        decisionHandler(.download)
        return
      }
      decisionHandler(.cancel)
      if action.navigationType == .linkActivated, target.scheme == "https",
        target.host == "codemon.io"
      {
        UIApplication.shared.open(target)
      }
    }

    func webView(
      _ webView: WKWebView, navigationAction: WKNavigationAction,
      didBecome download: WKDownload
    ) {
      download.delegate = self
    }

    func download(
      _ download: WKDownload, decideDestinationUsing response: URLResponse,
      suggestedFilename: String, completionHandler: @escaping (URL?) -> Void
    ) {
      guard let ext = ["image/png": "png", "image/gif": "gif"][response.mimeType ?? ""] else {
        completionHandler(nil)
        failure()
        return
      }
      let destination = FileManager.default.temporaryDirectory
        .appendingPathComponent("Codemon-\(UUID().uuidString).\(ext)")
      destinations[ObjectIdentifier(download)] = destination
      completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
      if let file = destinations.removeValue(forKey: ObjectIdentifier(download)) {
        share(file)
      }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
      destinations.removeValue(forKey: ObjectIdentifier(download))
      failure()
    }
  }
}
