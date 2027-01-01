//
//  CWnowApp.swift
//  CWnow
//
//  Created by gregg on 12/22/26.
//

import SwiftUI
import SwiftData

/// Makes sure that quitting never leaves the radio transmitting.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await CWReceiver.shared.shutDown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main
struct CWnowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    var sharedModelContainer: ModelContainer = {
        let schema = Schema([
            Item.self,
            LogItem.self,
            TrackedSite.self,
        ])
        let modelConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)

        do {
            return try ModelContainer(for: schema, configurations: [modelConfiguration])
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
    }()

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(sharedModelContainer)
        .commands {
            CommandGroup(replacing: .help) {
                Button("Send Poor Copy…") { CWReceiver.shared.isSendingSession = true }
                Button("Check My Radio…") { CWReceiver.shared.isCheckingRadio = true }
                // These open in the user's browser.
                Link("CWnow Help", destination: URL(string: "https://wonderly.org/cwnow/")!)
                Link("Privacy Policy", destination: URL(string: "https://wonderly.org/cwnow/privacy.html")!)
            }
        }
        Settings {
            SettingsTabs()
        }
    }
}
