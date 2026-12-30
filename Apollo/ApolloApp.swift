//
//  ApolloApp.swift
//  Apollo
//
//  Created by Joe Gasiorek on 9/15/25.
//

import SwiftUI
import UIKit

@main
struct ApolloApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var logStore = LogStore.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(logStore)
                .task {
                    BackgroundTaskManager.shared.scheduleAppRefresh()
                }
        }
    }
}
