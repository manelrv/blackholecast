import CarPlay
import UIKit

/// The CarPlay scene: a tab bar of lists that shows the Android Auto browse
/// tree (S2). Titles, items and artwork come from Dart through
/// `CarPlayBridge` (`blackholecast/carplay`); tapping an episode plays it and
/// opens Now Playing (S1).
class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private var interfaceController: CPInterfaceController?
  /// The templates on screen by node id, to refresh them on `changed`. Weak:
  /// a popped template drops out by itself.
  private let templates = NSMapTable<NSString, CPListTemplate>.strongToWeakObjects()

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didConnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = interfaceController
    // Empty until Dart answers; the engine may not exist yet.
    let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? ""
    interfaceController.setRootTemplate(
      CPListTemplate(title: name, sections: []), animated: false, completion: nil)
    CarPlayBridge.shared.onChanged = { [weak self] id in self?.refresh(id) }
    CarPlayBridge.shared.whenReady { [weak self] in self?.loadRoot(attempt: 1) }
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = nil
    CarPlayBridge.shared.onChanged = nil
    templates.removeAllObjects()
  }

  // MARK: Templates

  /// Dart registers its side of the channel after the engine starts, so an
  /// empty answer means "not yet": ask again a few times.
  private func loadRoot(attempt: Int) {
    CarPlayBridge.shared.children(of: "root") { [weak self] tabs in
      guard let self, let controller = self.interfaceController else { return }
      guard !tabs.isEmpty else {
        if attempt < 20 {
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.loadRoot(attempt: attempt + 1) }
        }
        return
      }
      let lists = tabs.map { tab -> CPListTemplate in
        let template = self.listTemplate(for: tab.id, title: tab.title)
        template.tabTitle = tab.title
        template.tabImage = UIImage(systemName: Self.symbol(for: tab.id)) ?? UIImage()
        return template
      }
      controller.setRootTemplate(CPTabBarTemplate(templates: lists), animated: false, completion: nil)
    }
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
    // One section, capped at what this head unit accepts at run time.
    guard CPListTemplate.maximumSectionCount >= 1 else { return [] }
    return [CPListSection(items: items.prefix(CPListTemplate.maximumItemCount).map(listItem))]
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
    if let url = node.artUri {
      CarPlayBridge.shared.image(at: url, size: size) { [weak item] image in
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
