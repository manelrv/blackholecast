import Flutter
import Testing
import UIKit

@testable import Runner

struct RunnerTests {

  /// T5 (odd/tasks/carplay.md): the phone's window shows a FlutterViewController
  /// on the app's single engine, and audio_service is registered on that engine
  /// (it binds to the first registrar, so it must never end up on another).
  /// Runs inside the hosted app, whose window scene has connected.
  @MainActor
  @Test func windowShowsTheSingleEngineWithAudioService() throws {
    let scene = try #require(
      UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = try #require(
      scene.windows.first { $0.isKeyWindow } ?? scene.windows.first)
    let controller = try #require(window.rootViewController as? FlutterViewController)
    let engine = controller.engine
    #expect(engine.viewController === controller)
    #expect(engine.hasPlugin("AudioServicePlugin"))
    let app = try #require(UIApplication.shared.delegate as? AppDelegate)
    #expect(app.startEngine() === engine)
  }

}
