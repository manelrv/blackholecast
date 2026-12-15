import CarPlay
import UIKit

/// The CarPlay scene: the car shows a tab bar of lists. T1 placeholder: the
/// tab titles are the four Android Auto tabs in English constants; T3 takes
/// the titles and items from Dart through the `blackholecast/carplay` channel.
class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
  private static let placeholderTabTitles = [
    "Up Next", "Continue listening", "Library", "Lists",
  ]

  private var interfaceController: CPInterfaceController?

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didConnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = interfaceController
    let tabs = Self.placeholderTabTitles.map { title in
      let template = CPListTemplate(title: title, sections: [])
      template.tabTitle = title
      template.tabImage = UIImage(systemName: "list.bullet") ?? UIImage()
      return template
    }
    interfaceController.setRootTemplate(CPTabBarTemplate(templates: tabs), animated: false, completion: nil)
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = nil
  }
}
