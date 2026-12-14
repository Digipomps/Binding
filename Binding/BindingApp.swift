//
//  BindingApp.swift
//  Binding
//
//  Created by Kjetil Hustveit on 16/12/2025.
//

import SwiftUI
import CellApple
#if os(macOS)
import AppKit
#endif

@main
struct BindingApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(BindingAppDelegate.self) private var appDelegate
    #endif
    #if os(macOS)
    @NSApplicationDelegateAdaptor(BindingMacAppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        WindowGroup {
            #if DEBUG && os(macOS)
            if IdentityLinkUIFixture.enabled {
                IdentityLinkUIFixtureView()
            } else {
                RootView().modifier(BindingPersonalButlerLifecycleModifier())
                    // Også i Debug: uten denne åpner hver haven://-lenke et nytt
                    // vindu (Kjetil fikk to vinduer 14.12 med Debug-bygget).
                    .modifier(BindingExternalEventsInExistingWindow())
            }
            #else
            RootView().modifier(BindingPersonalButlerLifecycleModifier())
                .modifier(BindingExternalEventsInExistingWindow())
            #endif
        }
#if os(macOS)
        .restorationBehavior(.disabled)
        // En haven://-lenke (fra HAVEN Agent) skal gå til vinduet som alt er
        // åpent. Uten dette lager SwiftUI et nytt vindu per lenke; Kjetil fikk
        // tre vinduer 27.10 og ingen av dem viste siden.
        .handlesExternalEvents(matching: ["*"])
#endif
#if os(macOS)
        .commands {
            CommandMenu("Min entitet") {
                Button("Utvid min entitet …") { IdentityLinkFlowPresenter.shared.presentScanner() }
            }
            BindingConferenceAutomationCommands()
            CommandGroup(after: .appSettings) {
                DatabaseKeyCustodyCommand()
            }
        }
#endif
#if os(macOS)
        Window("Private celledata", id: "database-key-custody") {
            DatabaseKeyCustodyView()
        }
#endif
    }
}

#if os(macOS)
struct BindingConferenceAutomationCommands: Commands {
    var body: some Commands {
        if ContentView.conferenceAutomationGlobalOptInEnabled(
            environment: ProcessInfo.processInfo.environment,
            launchArguments: ProcessInfo.processInfo.arguments,
            persistedOptIn: UserDefaults.standard.bool(forKey: ContentView.conferenceAutomationDefaultsKey)
        ) {
            CommandMenu("Conference Automation") {
                Button(ContentView.ConferenceAutomationHook.openLauncher.title) {
                    post(.openLauncher)
                }
                Button(ContentView.ConferenceAutomationHook.openParticipantPortal.title) {
                    post(.openParticipantPortal)
                }
                Button(ContentView.ConferenceAutomationHook.openConferenceMVP.title) {
                    post(.openConferenceMVP)
                }
                Button(ContentView.ConferenceAutomationHook.openPublicSurface.title) {
                    post(.openPublicSurface)
                }
                Button(ContentView.ConferenceAutomationHook.openControlTower.title) {
                    post(.openControlTower)
                }
                Button(ContentView.ConferenceAutomationHook.openSponsorFollowUp.title) {
                    post(.openSponsorFollowUp)
                }
                Button(ContentView.ConferenceAutomationHook.openAIAssistant.title) {
                    post(.openAIAssistant)
                }
                Button(ContentView.ConferenceAutomationHook.logAIAssistantState.title) {
                    post(.logAIAssistantState)
                }
                Button(ContentView.ConferenceAutomationHook.openIdentityLink.title) {
                    post(.openIdentityLink)
                }
                if BindingPersonalCopilotV1Policy.agentSetupWorkbenchEnabled {
                    Divider()

                    Button(ContentView.ConferenceAutomationHook.openAgentSetupWorkbench.title) {
                        post(.openAgentSetupWorkbench)
                    }
                    Button(ContentView.ConferenceAutomationHook.installAgent.title) {
                        post(.installAgent)
                    }
                    Button(ContentView.ConferenceAutomationHook.startAgent.title) {
                        post(.startAgent)
                    }
                    Button(ContentView.ConferenceAutomationHook.connectAgent.title) {
                        post(.connectAgent)
                    }
                    Button(ContentView.ConferenceAutomationHook.queueAgentSafariReview.title) {
                        post(.queueAgentSafariReview)
                    }
                    Button(ContentView.ConferenceAutomationHook.approveAgentReview.title) {
                        post(.approveAgentReview)
                    }
                    Button(ContentView.ConferenceAutomationHook.stopAgent.title) {
                        post(.stopAgent)
                    }
                }

                Divider()

                Button(ContentView.ConferenceAutomationHook.focusAneSolberg.title) {
                    post(.focusAneSolberg)
                }
                Button(ContentView.ConferenceAutomationHook.startChatWithFocusedParticipant.title) {
                    post(.startChatWithFocusedParticipant)
                }
                Button(ContentView.ConferenceAutomationHook.openFocusedChatWorkbench.title) {
                    post(.openFocusedChatWorkbench)
                }

                Divider()

                Button(ContentView.ConferenceAutomationHook.windowCompact.title) {
                    post(.windowCompact)
                }
                Button(ContentView.ConferenceAutomationHook.windowTall.title) {
                    post(.windowTall)
                }
                Button(ContentView.ConferenceAutomationHook.windowWide.title) {
                    post(.windowWide)
                }
                Button(ContentView.ConferenceAutomationHook.centerWindow.title) {
                    post(.centerWindow)
                }
            }
        }
    }

    private func post(_ hook: ContentView.ConferenceAutomationHook) {
        BindingConferenceAutomationBridge.post(
            hook: hook,
            targetWindowNumber: NSApp.keyWindow?.windowNumber
                ?? NSApp.mainWindow?.windowNumber
                ?? NSApp.orderedWindows.first(where: \.isVisible)?.windowNumber
        )
    }
}
#endif

#if os(macOS)
private struct DatabaseKeyCustodyCommand: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Private celledata …") { openWindow(id: "database-key-custody") }
    }
}
#endif

/// macOS: la det åpne vinduet ta imot haven://-lenker, i stedet for at hver
/// lenke åpner et nytt vindu. Gjør ingenting på iOS.
struct BindingExternalEventsInExistingWindow: ViewModifier {
    func body(content: Content) -> some View {
#if os(macOS)
        content.handlesExternalEvents(preferring: ["*"], allowing: ["*"])
#else
        content
#endif
    }
}
