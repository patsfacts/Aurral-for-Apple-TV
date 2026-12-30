import AurralKit
import SwiftUI

@main
struct AurralTVApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    init() {
        Typeface.register()
        Screensaver.bringOver()
    }

    var body: some Scene {
        WindowGroup {
            // The pages stay where they were under a question, to go back to.
            ZStack {
                if model.session != nil { MainScreen().id(model.visit) }
                if let who = model.who { WhoScreen(who: who).disabled(model.signingIn != nil).accessibilityHidden(model.signingIn != nil) }
                if let signingIn = model.signingIn {
                    SignInScreen(kind: signingIn.person.flatMap { model.people[$0] }.map(SignInScreen.Kind.again) ?? .another).id(signingIn.person)
                } else if model.session == nil, model.isAlone {
                    SignInScreen(kind: .first)
                }
            }
            .onOpenURL { model.open($0) }
            .onChange(of: phase, initial: true) {
                switch phase {
                case .active: model.cameForward()
                case .background: model.wentAway()
                default: break
                }
            }
            .environment(model)
            .environment(model.player)
            .environment(model.images)
        }
    }
}
