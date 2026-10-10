//
//  SceneDelegate.swift
//  SophonExample
//
//  Minimal example app demonstrating the Sophon clients.
//

import UIKit

@MainActor
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UINavigationController(rootViewController: ExampleCatalogViewController())
        window.makeKeyAndVisible()
        self.window = window
    }

    /// Every return to the foreground passes through here. A Keychain answer
    /// cached while the device was locked may be wrong now, so the screens
    /// read again.
    func sceneDidBecomeActive(_ scene: UIScene) {
        ExampleProviders.keychainMayHaveChanged()
    }
}
