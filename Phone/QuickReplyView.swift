import LocalAuthentication
import SwiftUI

struct QuickReplyView: View {
  @ObservedObject var controller: PhoneController
  let deviceID: String
  let activity: Activity?
  var isSheet = false
  var conversationID: String? = nil
  private var thread: String? { conversationID ?? activity?.id }

  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dismiss) private var dismiss
  @State private var paired = false
  @State private var pairingKey = ""
  @State private var confirmForget = false
  @State private var mailbox: QuickReplyMailbox?
  @State private var appeared = false
  @State private var draft = ""
  @State private var busy = false
  @State private var errorMessage: String?
  @State private var refreshID = 0

  private var report: MacReport? { controller.state.devices[deviceID] }

  private var offer: QuickReplyOffer? {
    guard let thread else { return nil }
    return mailbox?.destination(for: thread)
  }

  private var requests: [QuickReplyRequest] {
    guard let thread else { return mailbox?.requests ?? [] }
    return mailbox?.requests.filter { $0.sessionID == thread } ?? []
  }

  private var turns: [ChatTurn] {
    guard let thread, let window = mailbox?.window, window.sessionID == thread else { return [] }
    return window.turns ?? []
  }

  private var working: Bool {
    if let last = turns.last { return last.running }
    return report?.activities.first { $0.id == thread }?.running == true
  }

  private var online: Bool {
    report?.quickReplyEnabled == true && report?.stale == false &&
      controller.syncIssue == nil && controller.accountStatus == .available
  }

  private var canSend: Bool { online && offer != nil && errorMessage == nil }

  private var title: String {
    guard let thread else { return "Chat" }
    return activity?.title ?? mailbox?.title(for: thread) ?? "Codex"
  }

  @ViewBuilder private var issue: some View {
    if let errorMessage {
      Button(action: reload) {
        Label(errorMessage + " Tap to retry.", systemImage: "exclamationmark.triangle")
          .font(.callout).foregroundStyle(.orange)
      }
      .disabled(busy)
    } else if !online {
      Label("Check iCloud and make sure your Mac is awake.", systemImage: "icloud.slash")
        .font(.callout).foregroundStyle(.secondary)
    }
  }

  private var conversations: some View {
    List {
      Section {
        Label(report?.name ?? "Mac", systemImage: "desktopcomputer")
        issue
      }
      if let mailbox {
        if mailbox.threadIDs.isEmpty {
          ContentUnavailableView("No conversations yet", systemImage: "bubble.left.and.bubble.right",
            description: Text("Unread local Codex conversations and recent chats appear here."))
        } else {
          Section("Conversations") {
            ForEach(mailbox.threadIDs, id: \.self) { id in
              let last = mailbox.requests.first { $0.sessionID == id }
              let preview = mailbox.offers.first { $0.sessionID == id }?.preview
              NavigationLink {
                QuickReplyView(controller: controller, deviceID: deviceID, activity: nil, conversationID: id)
                  .id(id)
              } label: {
                VStack(alignment: .leading, spacing: 5) {
                  HStack {
                    Text(mailbox.title(for: id)).font(.headline).lineLimit(1)
                    Spacer()
                    if let last { Text(last.created, style: .relative).font(.caption).foregroundStyle(.secondary) }
                  }
                  if let last, last.isPending {
                    Label(last.statusLabel, systemImage: "clock").font(.subheadline).foregroundStyle(.secondary)
                  } else {
                    Text(verbatim: last?.displayResult ?? preview ?? "Open conversation")
                      .font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
                  }
                }
                .padding(.vertical, 4)
              }
            }
          }
        }
      } else if errorMessage == nil {
        ProgressView("Loading chats…")
      }
      Section {
        Button("Forget Pairing", role: .destructive) { confirmForget = true }
          .confirmationDialog("Forget this pairing?", isPresented: $confirmForget) {
            Button("Forget Pairing", role: .destructive, action: forget)
          } message: {
            Text("Removes the key from this iPhone. Revoke access on the Mac to disconnect all phones. Queued messages may still run.")
          }
      } footer: {
        Text("Chat keeps up to 10 recent exchanges across this Mac’s conversations for 24 hours.")
      }
    }
    .refreshable { reload() }
  }

  private func precedesHistory(_ request: QuickReplyRequest) -> Bool {
    guard request.status == .completed, let first = turns.first,
      !turns.contains(where: request.matches) else { return false }
    // The first turn in the window may itself be a phone exchange.
    if let anchor = requests.firstIndex(where: { $0.matches(first) }),
      let index = requests.firstIndex(where: { $0.id == request.id }) {
      return index > anchor
    }
    return !turns.contains { $0.id == request.marker } && turns.count == 6
  }

  private func conversation(_ id: String) -> some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          Label(report?.name ?? "Mac", systemImage: "desktopcomputer")
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
          if mailbox == nil && errorMessage == nil { ProgressView("Loading chat…") }
          ForEach(requests.reversed().filter(precedesHistory)) { request in
            ChatExchange(request: request)
          }
          ForEach(turns) { turn in
            let match = requests.first { $0.matches(turn) }
            if let match {
              ChatExchange(request: match)
            } else if !(turn.running && requests.contains { $0.status == .running && $0.prompt == turn.prompt }) {
              if !turn.prompt.isEmpty {
                Text(verbatim: turn.prompt).textSelection(.enabled)
                  .padding(.horizontal, 14).padding(.vertical, 10)
                  .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
                  .padding(.leading, 38).frame(maxWidth: .infinity, alignment: .trailing)
              }
              if !turn.answer.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                  Label("Codex", systemImage: "terminal").font(.caption.bold()).foregroundStyle(.secondary)
                  Text(verbatim: turn.answer).textSelection(.enabled)
                }
              }
            }
          }
          ForEach(requests.reversed().filter { request in
            !turns.contains(where: request.matches) && !precedesHistory(request)
          }) { request in
            ChatExchange(request: request)
            if request.canRetry && request.id == requests.first(where: { $0.afterID == nil })?.id,
              mailbox?.offers.first(where: { $0.sessionID == id })?.marker == request.marker {
              Button("Retry") { Task { await send(nil, retry: request) } }
                .disabled(busy || !online)
            }
          }
          if let latest = mailbox?.offers.first(where: { $0.sessionID == id }),
            !turns.contains(where: { $0.id == latest.marker }),
            !requests.contains(where: { $0.marker == latest.marker }),
            requests.first?.result?.hasPrefix(String(latest.preview.prefix(1599))) != true {
            VStack(alignment: .leading, spacing: 6) {
              Label("Codex", systemImage: "terminal").font(.caption.bold()).foregroundStyle(.secondary)
              Text(verbatim: latest.preview).textSelection(.enabled)
            }
          }
          if working && !requests.contains(where: { $0.status == .running }) {
            ProgressView("Codex is working…").font(.callout)
          } else if mailbox != nil && offer == nil && requests.isEmpty && errorMessage == nil {
            if mailbox?.window?.turns == nil { ProgressView("Loading conversation…") }
            else { Text("This conversation is unavailable.").foregroundStyle(.secondary) }
          }
          issue
          Color.clear.frame(height: 1).id("end")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
      }
      .defaultScrollAnchor(.bottom)
      .refreshable { reload() }
      .onChange(of: requests) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
      .safeAreaInset(edge: .bottom, spacing: 0) { composer }
    }
  }

  var body: some View {
    Group {
      if let report {
        if let activity, controller.isFixtureMode {
          Form {
            Section(activity.agent) {
              Text(activity.title)
              if activity.running { Label("Running", systemImage: "bolt.fill") }
              if !activity.replies.isEmpty { Label("Unread", systemImage: "bell.badge") }
            }
            Text("Demo conversation").foregroundStyle(.secondary)
          }
        } else if paired && report.quickReplyEnabled == true {
          if let thread { conversation(thread) } else { conversations }
        } else {
          Form {
            Label(report.name, systemImage: "desktopcomputer")
            if report.quickReplyEnabled == true {
              if let errorMessage { Text(errorMessage).foregroundStyle(.orange) }
              pairing
            } else {
              Text("On your Mac, enable Chat in Codemon Settings → iCloud sync.")
              if paired { Button("Forget Pairing", role: .destructive, action: forget) }
            }
          }
        }
      } else {
        ContentUnavailableView("Mac unavailable", systemImage: "desktopcomputer",
          description: Text("Check your Apple Account and refresh the dashboard."))
      }
    }
    .privacySensitive()
    .navigationTitle(title)
    .navigationBarTitleDisplayMode(.inline)
    .interactiveDismissDisabled(busy)
    .scrollDismissesKeyboard(.interactively)
    .toolbar {
      if isSheet {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") { dismiss() }.disabled(busy)
        }
      }
    }
    .onAppear { appeared = true; reload() }
    .onDisappear { appeared = false }
    .task(id: refreshID) {
      await load()
    }
    .onChange(of: report?.quickReplyEnabled) { _, _ in
      mailbox = nil
      reload()
    }
    .onChange(of: requests, initial: true) { _, shown in
      guard scenePhase == .active, thread != nil, appeared else { return }
      let finished = Set(shown.filter { !$0.isPending }.map(\.id))
      if !finished.isEmpty { controller.clearQuickReplies(deviceID: deviceID, seen: finished) }
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active && !busy { refreshID += 1 }
      if phase == .background {
        pairingKey = ""
        mailbox = nil
        refreshID += 1
      }
    }
  }

  private var pairing: some View {
    Section {
      SecureField("Pairing key", text: $pairingKey)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .disabled(busy)
      Button {
        Task { await pair() }
      } label: {
        if busy { ProgressView("Pairing…") } else { Text("Pair with Mac") }
      }
      .disabled(pairingKey.isEmpty || busy)
      .accessibilityIdentifier("quickReply.pair")
    } header: {
      Text("Pair this iPhone")
    } footer: {
      Text("On your Mac, choose Codemon Settings → iCloud sync → Chat → Copy pairing key. Paste the key here. This iPhone stores it in Keychain to decrypt previews and send follow-ups.")
    }
  }

  private var composer: some View {
    VStack(alignment: .leading, spacing: 6) {
      Divider()
      HStack(alignment: .bottom, spacing: 10) {
        TextField("Message Codex", text: $draft, axis: .vertical)
          .lineLimit(1...6).padding(.horizontal, 14).padding(.vertical, 10)
          .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
          .disabled(busy).accessibilityIdentifier("chat.message")
        Button {
          guard let offer else { return }
          Task { await send(offer) }
        } label: {
          if busy { ProgressView().frame(width: 44, height: 44) }
          else {
            Image(systemName: "arrow.up.circle.fill").font(.system(size: 34)).frame(width: 44, height: 44)
          }
        }
        .disabled(!canSend || busy || draft.count > 4000 || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityLabel(requests.first?.isPending == true ? "Queue message" : "Send message")
        .accessibilityIdentifier("chat.send")
      }.padding(.horizontal, 12)
      if report?.quickReplyOpenSessions == true && !draft.isEmpty {
        Text("Codex may edit files or run commands on your Mac.")
          .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
      }
      if draft.count > 3500 {
        Text("\(draft.count) / 4000").foregroundStyle(draft.count > 4000 ? Color.red : Color.secondary)
          .font(.caption).padding(.horizontal)
      } else if working || requests.first?.isPending == true {
        Text("The next message will wait for Codex to finish.").font(.caption).foregroundStyle(.secondary).padding(.horizontal)
      }
    }
    .padding(.bottom, 8).background(.bar)
  }

  private func reload() {
    errorMessage = nil
    refreshID += 1
  }

  private func forget() {
    do {
      try QuickReplyKey.remove(deviceID: deviceID)
      controller.clearQuickReplies(deviceID: deviceID)
      paired = false
      mailbox = nil
      reload()
    } catch { errorMessage = error.localizedDescription }
  }

  @MainActor
  private func pair() async {
    guard !busy else { return }
    let key = pairingKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard Data(base64Encoded: key)?.count == 32 else {
      errorMessage = "Paste the complete pairing key from this Mac."
      return
    }
    busy = true
    defer { busy = false }
    do {
      let snapshot = try await QuickReplyStore.fetch(deviceID: deviceID, key: key)
      guard report?.quickReplyEnabled == true, scenePhase == .active else { return }
      try QuickReplyKey.save(key, deviceID: deviceID)
      pairingKey = ""
      paired = true
      errorMessage = nil
      mailbox = snapshot
      reload()
    } catch { errorMessage = error.localizedDescription }
  }

  @MainActor
  private func send(_ offer: QuickReplyOffer?, retry: QuickReplyRequest? = nil) async {
    let allowOpenSession = report?.quickReplyOpenSessions == true
    func valid() -> Bool {
      if allowOpenSession && report?.quickReplyOpenSessions != true { return false }
      if let retry { return online && retry.canRetry && requests.contains(retry) }
      return canSend && offer != nil && self.offer == offer
    }
    guard valid(), !busy else { return }
    guard let key = QuickReplyKey.load(deviceID: deviceID) else {
      errorMessage = QuickReplyKey.Failure.keychain.localizedDescription
      return
    }
    busy = true
    defer { busy = false }
    let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    let context = LAContext()
    do {
      guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
        localizedReason: allowOpenSession
          ? "Send to Codex on your Mac. Codex may edit files or run commands."
          : "Send to Codex on your Mac.") else { return }
    } catch {
      errorMessage = "Authentication required. No message was sent."
      return
    }
    guard valid(), scenePhase != .background,
      QuickReplyKey.load(deviceID: deviceID) == key else {
      errorMessage = "This conversation changed. Check the latest reply before sending."
      return
    }
    do {
      let request: QuickReplyRequest
      if let retry {
        request = try await QuickReplyStore.retry(deviceID: deviceID, key: key, id: retry.id, allowOpenSession: allowOpenSession)
        mailbox?.requests.removeAll { $0.id == retry.id }
      } else if let offer {
        request = try await QuickReplyStore.send(deviceID: deviceID, key: key, offer: offer, prompt: prompt, allowOpenSession: allowOpenSession)
      } else { return }
      controller.trackQuickReply(request, deviceID: deviceID)
      mailbox?.requests.removeAll { $0.id == request.id }
      mailbox?.requests.insert(request, at: 0)
      if retry == nil { draft = "" }
      reload()
    } catch {
      errorMessage = "Couldn’t confirm delivery. \(error.localizedDescription)"
    }
  }

  @MainActor
  private func load() async {
    guard !controller.isFixtureMode, scenePhase == .active else { return }
    if let thread, !thread.hasPrefix("Codex/") { return }
    guard let key = QuickReplyKey.load(deviceID: deviceID) else {
      paired = false
      return
    }
    paired = true
    var requested = false
    while !Task.isCancelled, scenePhase == .active, report?.quickReplyEnabled == true {
      do {
        let snapshot: QuickReplyMailbox
        if let thread, !requested {
          snapshot = try await QuickReplyStore.openChat(deviceID: deviceID, key: key, id: thread)
          requested = true
        } else {
          snapshot = try await QuickReplyStore.fetch(deviceID: deviceID, key: key)
          if snapshot.window == nil { requested = false }
        }
        guard !Task.isCancelled, paired, appeared, !busy else { return }
        mailbox = snapshot
        errorMessage = nil
        let waiting = requests.contains(where: { $0.isPending }) || (thread != nil && (working || snapshot.window?.turns == nil))
        guard waiting || thread != nil else { return }
        try await Task.sleep(for: .seconds(waiting ? 4 : 20))
      } catch {
        if !Task.isCancelled {
          if error as? QuickReplyError == .unavailable { mailbox = nil }
          errorMessage = error.localizedDescription
        }
        return
      }
    }
  }
}

private extension QuickReplyRequest {
  func matches(_ turn: ChatTurn) -> Bool {
    guard status == .completed else { return false }
    if let answerID { return answerID == turn.id }
    // Exchanges sent before answer IDs were recorded.
    guard let result, !turn.prompt.isEmpty, !turn.answer.isEmpty else { return false }
    return QuickReplyEngine.excerpt(prompt, limit: 1200) == turn.prompt &&
      QuickReplyEngine.excerpt(result, limit: 1600) == turn.answer
  }

  var displayResult: String? {
    if status == .failed && canRetry { return "Message wasn’t sent." }
    return result
  }

  var statusLabel: String {
    switch status {
    case .queued: return afterID == nil && waitingForTurn != true ? "Waiting for Mac" : "Queued"
    case .running: return "Codex is working"
    case .completed: return "Codex"
    case .failed: return "Couldn’t send"
    }
  }
}

private struct ChatExchange: View {
  let request: QuickReplyRequest

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .trailing, spacing: 4) {
        Text(verbatim: request.prompt)
          .textSelection(.enabled)
          .padding(.horizontal, 14).padding(.vertical, 10)
          .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 18))
        Text(request.created, style: .time).font(.caption2).foregroundStyle(.secondary)
      }
      .padding(.leading, 38).frame(maxWidth: .infinity, alignment: .trailing)
      HStack(spacing: 6) {
        if request.isPending { ProgressView().controlSize(.small) }
        else { Image(systemName: request.status == .failed ? "exclamationmark.triangle" : "terminal") }
        Text(request.statusLabel)
      }
      .font(.caption.bold()).foregroundStyle(request.status == .failed ? Color.orange : Color.secondary)
      if !request.canRetry, let result = request.displayResult {
        Text(verbatim: result).textSelection(.enabled)
      }
    }
  }
}
