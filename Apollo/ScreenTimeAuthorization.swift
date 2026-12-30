//
//  ScreenTimeAuthorization.swift
//  Apollo
//
//  Created by Joe Gasiorek on 9/15/25.
//

import Foundation
import FamilyControls

@MainActor
enum ScreenTimeAuthorization {
    static func requestAuthorization(for mode: ScreenTimeAuthMode? = nil) async throws {
        let resolvedMode = mode ?? ApolloConfig.shared.authMode
        switch resolvedMode {
        case .individual:
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
        case .child:
            try await AuthorizationCenter.shared.requestAuthorization(for: .child)
        }
    }

    static var authorizationStatus: AuthorizationStatus {
        AuthorizationCenter.shared.authorizationStatus
    }
}
