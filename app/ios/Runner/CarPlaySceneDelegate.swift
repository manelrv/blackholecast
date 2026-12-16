import CarPlay
import UIKit

/// The CarPlay scene: a tab bar of lists that shows the Android Auto browse
/// tree (S2). Titles, items and artwork come from Dart through
/// `CarPlayBridge` (`blackholecast/carplay`); tapping an episode plays it and
/// opens Now Playing (S1).
class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate,
  CPNowPlayingTemplateObserver
{
  private var interfaceController: CPInterfaceController?
  /// The templates on screen by node id, to refresh them on `changed`. Weak:
  /// a popped template drops out by itself.
  private let templates = NSMapTable<NSString, CPListTemplate>.strongToWeakObjects()
  /// The tab bar is on screen; stops the retries of `loadRoot`.
  private var rootLoaded = false
  /// Changes on every connect and disconnect: a reply for an older connection
  /// is dropped.
  private var connection = 0
  /// A root request (or the tab bar being set) is running: at most one.
  private var rootInFlight = false
  /// "ready" arrived while a request was running: ask again at once if its
  /// answer is empty.
  private var askAgain = false
  /// The next timed retry; cancelled on disconnect and on "ready".
  private var retry: DispatchWorkItem?
  /// The Up Next tab's title (Dart's text), for the Now Playing button.
  private var upNextTitle: String?
  private static let upNextId = "tab:up_next"

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didConnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = interfaceController
    connection += 1
    resetRootLoading()
    configureNowPlaying()
    CarPlayBridge.shared.onLiveChanged = { [weak self] _ in self?.configureNowPlaying() }
    // Empty until Dart answers.
    let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ""
    interfaceController.setRootTemplate(
      CPListTemplate(title: name, sections: []), animated: false, completion: nil)
    // A car launch has no phone window scene: start the app's engine (and with
    // it Dart) from here when nothing has yet. Same engine the window scene
    // uses later (AppDelegate.startEngine). If it cannot start, the placeholder
    // stays; the next connection tries again.
    guard (UIApplication.shared.delegate as? AppDelegate)?.startEngine() != nil else { return }
    CarPlayBridge.shared.onChanged = { [weak self] id in self?.refresh(id) }
    // Dart says "ready" once its side of the channel exists: ask for the root
    // then. The timed retries of `loadRoot` stay as a bounded fallback.
    let token = connection
    CarPlayBridge.shared.onDartReady = { [weak self] in
      guard let self, self.connection == token else { return }
      self.retry?.cancel()
      if self.rootInFlight { self.askAgain = true } else { self.loadRoot(attempt: 1, token: token) }
    }
    CarPlayBridge.shared.whenReady { [weak self] in
      guard let self, self.connection == token else { return }
      self.loadRoot(attempt: 1, token: token)
    }
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = nil
    connection += 1
    resetRootLoading()
    CarPlayBridge.shared.onChanged = nil
    CarPlayBridge.shared.onDartReady = nil
    CarPlayBridge.shared.onLiveChanged = nil
    CPNowPlayingTemplate.shared.remove(self)
    templates.removeAllObjects()
  }

  // MARK: Now Playing

  /// One observer per connection (removed on disconnect). The SDK has no
  /// "rate button enabled" flag: the rate button is a
  /// `CPNowPlayingPlaybackRateButton`. The system does not cycle the rates
  /// itself (device check), so its handler asks Dart for the next speed
  /// (`cycleSpeed`); the label follows the playback rate the player publishes.
  /// A live station (D52) has no speed, no queue and no podcast: Dart says so
  /// in "playbackOptions" and Now Playing shows none of those three buttons.
  /// (The skip and rate remote commands are already off: audio_service enables
  /// them from the actions the live state has none of.)
  private func configureNowPlaying() {
    let live = CarPlayBridge.shared.live
    let template = CPNowPlayingTemplate.shared
    template.remove(self)
    template.add(self)
    template.isUpNextButtonEnabled = !live
    template.isAlbumArtistButtonEnabled = !live
    template.updateNowPlayingButtons(
      live ? [] : [CPNowPlayingPlaybackRateButton { _ in CarPlayBridge.shared.cycleSpeed { _ in } }])
  }

  func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
    let title = upNextTitle ?? ""
    push(id: Self.upNextId, title: title, register: false)
  }

  func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
    CarPlayBridge.shared.nowPlayingPodcast { [weak self] podcast in
      guard let self, let podcast else { return }
      self.push(id: podcast.id, title: podcast.title, register: true)
    }
  }

  /// Pushes the list of node `id` once its items arrive.
  private func push(id: String, title: String, register: Bool) {
    // CarPlay allows five templates in the stack.
    guard let controller = interfaceController, controller.templates.count < 5 else { return }
    CarPlayBridge.shared.children(of: id) { [weak self] items in
      guard let self, let controller = self.interfaceController, controller.templates.count < 5
      else { return }
      let template = CPListTemplate(title: title, sections: self.sections(for: items))
      // The Up Next tab is already registered for refresh; keep that entry.
      if register { self.templates.setObject(template, forKey: id as NSString) }
      controller.pushTemplate(template, animated: true, completion: nil)
    }
  }

  // MARK: Templates

  private func resetRootLoading() {
    retry?.cancel()
    retry = nil
    rootLoaded = false
    rootInFlight = false
    askAgain = false
  }

  /// Dart registers its side of the channel after the engine starts and then
  /// sends "ready" (`onDartReady`), so an empty answer means "not yet": ask
  /// again every 1.5 s, 20 times at most, in case "ready" never comes. One
  /// request at a time; replies of an older connection are dropped (`token`);
  /// the root counts as loaded only once the tab bar is on screen.
  private func loadRoot(attempt: Int, token: Int) {
    guard token == connection, !rootLoaded, !rootInFlight else { return }
    rootInFlight = true
    askAgain = false
    CarPlayBridge.shared.children(of: "root") { [weak self] tabs in
      guard let self, self.connection == token, let controller = self.interfaceController else {
        return
      }
      guard !tabs.isEmpty else {
        self.rootInFlight = false
        self.scheduleRetry(after: attempt, token: token)
        return
      }
      self.upNextTitle = tabs.first { $0.id == Self.upNextId }?.title
      CPNowPlayingTemplate.shared.upNextTitle = self.upNextTitle ?? ""
      let lists = tabs.map { tab -> CPListTemplate in
        let template = self.listTemplate(for: tab.id, title: tab.title)
        if let empty = tab.emptyTitle, !empty.isEmpty {
          template.emptyViewTitleVariants = [empty]
        }
        template.tabTitle = tab.title
        template.tabImage = UIImage(systemName: Self.symbol(for: tab.id)) ?? UIImage()
        return template
      }
      controller.setRootTemplate(CPTabBarTemplate(templates: lists), animated: false) {
        [weak self] success, _ in
        DispatchQueue.main.async {
          guard let self, self.connection == token else { return }
          self.rootInFlight = false
          if success {
            self.rootLoaded = true
          } else {
            self.scheduleRetry(after: attempt, token: token)
          }
        }
      }
    }
  }

  /// After attempt `attempt` found nothing: at once when "ready" came meanwhile,
  /// else in 1.5 s; none after 20 attempts.
  private func scheduleRetry(after attempt: Int, token: Int) {
    guard attempt < 20 else { return }
    if askAgain { return loadRoot(attempt: attempt + 1, token: token) }
    retry?.cancel()
    let work = DispatchWorkItem { [weak self] in
      self?.loadRoot(attempt: attempt + 1, token: token)
    }
    retry = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
  }

  private static func symbol(for tabId: String) -> String {
    switch tabId {
    case "tab:up_next": return "text.line.first.and.arrowtriangle.forward"
    case "tab:continue": return "play.circle"
    case "tab:library": return "books.vertical"
    case "tab:lists": return "list.bullet"
    default: return "list.bullet"
    }
  }

  /// An empty list for node `id`, filled when Dart answers.
  private func listTemplate(for id: String, title: String) -> CPListTemplate {
    let template = CPListTemplate(title: title, sections: [])
    templates.setObject(template, forKey: id as NSString)
    refresh(id)
    return template
  }

  /// Fetches the node again and replaces the items of its template, if it is
  /// on screen. Navigation is untouched.
  private func refresh(_ id: String) {
    guard templates.object(forKey: id as NSString) != nil else { return }
    CarPlayBridge.shared.children(of: id) { [weak self] items in
      guard let self, let template = self.templates.object(forKey: id as NSString) else { return }
      template.updateSections(self.sections(for: items))
    }
  }

  private func sections(for items: [CarPlayItem]) -> [CPListSection] {
    // Capped at what this head unit accepts at run time.
    guard CPListTemplate.maximumSectionCount >= 1 else { return [] }
    let capped = Array(items.prefix(CPListTemplate.maximumItemCount))
    // Consecutive items with the same `section` header form one section (the
    // Library tab: Emisoras, Podcasts). A head unit that takes fewer sections
    // than there are gets one without headers, as every other list has.
    var groups: [(header: String?, items: [CarPlayItem])] = []
    for item in capped {
      if let last = groups.last, last.header == item.section {
        groups[groups.count - 1].items.append(item)
      } else {
        groups.append((item.section, [item]))
      }
    }
    guard groups.count > 1, groups.count <= CPListTemplate.maximumSectionCount,
      groups.allSatisfy({ $0.header != nil })
    else {
      return [CPListSection(items: capped.map(listItem))]
    }
    return groups.map {
      CPListSection(items: $0.items.map(listItem), header: $0.header, sectionIndexTitle: nil)
    }
  }

  private func listItem(_ node: CarPlayItem) -> CPListItem {
    let size = CPListItem.maximumImageSize
    let placeholder = UIImage(systemName: node.playable ? "waveform" : "square.stack")
    let item = CPListItem(text: node.title, detailText: node.subtitle, image: placeholder)
    item.accessoryType = node.playable ? .none : .disclosureIndicator
    if node.playable, let completion = node.completion {
      item.playbackProgress = CGFloat(min(max(completion, 0), 1))
    }
    item.handler = { [weak self] _, done in
      guard let self else { return done() }
      if node.playable {
        self.play(node, done: done)
      } else {
        self.open(node, done: done)
      }
    }
    // A cached file alone is enough: plain-http covers come with artPath but
    // no artUri (App Transport Security), and the file is local.
    if let url = node.artUri ?? node.artPath.map({ URL(fileURLWithPath: $0) }) {
      CarPlayBridge.shared.image(at: url, path: node.artPath, size: size) { [weak item] image in
        item?.setImage(image)
      }
    }
    return item
  }

  // MARK: Taps

  /// Drill-down: pushes the node's list once its items arrive.
  private func open(_ node: CarPlayItem, done: @escaping () -> Void) {
    // CarPlay allows five templates in the stack.
    guard let controller = interfaceController, controller.templates.count < 5 else { return done() }
    CarPlayBridge.shared.children(of: node.id) { [weak self] items in
      guard let self, let controller = self.interfaceController else { return done() }
      let template = CPListTemplate(title: node.title, sections: self.sections(for: items))
      self.templates.setObject(template, forKey: node.id as NSString)
      controller.pushTemplate(template, animated: true) { _, _ in done() }
    }
  }

  private func play(_ node: CarPlayItem, done: @escaping () -> Void) {
    CarPlayBridge.shared.play(node.id) { [weak self] started in
      guard started, let controller = self?.interfaceController else { return done() }
      if controller.topTemplate is CPNowPlayingTemplate {
        done()
      } else if let nowPlaying = controller.templates.first(where: { $0 is CPNowPlayingTemplate }) {
        controller.pop(to: nowPlaying, animated: true) { _, _ in done() }
      } else {
        controller.pushTemplate(CPNowPlayingTemplate.shared, animated: true) { _, _ in done() }
      }
    }
  }
}
