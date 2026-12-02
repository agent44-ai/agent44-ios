import Agent44
import SwiftUI
import UIKit
import UserNotifications

/// Sets agent44 up at launch and passes it the push token and notification taps.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let key = (Bundle.main.object(forInfoDictionaryKey: "A44PublicKey") as? String) ?? ""
        Agent44.configure(
            // Without one, the SDK's screens say so and how to get a key.
            publicKey: key,
            welcomeMessages: [.text("Hi there 👋 What can we help you with?")],
            deepLinkSchemes: ["agent44example"],
            onError: { error, context in print("agent44 [\(context.name)]: \(error)") }
        )
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, _ in
            guard granted else { return }
            DispatchQueue.main.async { application.registerForRemoteNotifications() }
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { await Agent44.setPushToken(deviceToken) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { _ = Agent44.handle(response) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await MainActor.run { Agent44.presentationOptions(for: notification) }
    }
}

@main
struct ExampleApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup { ContentView().agent44Launcher() }
    }
}
