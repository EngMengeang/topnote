// Signing in to Google, inside TopNote. The password is typed on Google's own page; TopNote never sees it.
import SwiftUI

struct Welcome: View {
    @ObservedObject var model: Model

    var body: some View {
        let z = model.zoom
        VStack(spacing: 10 * z) {
            switch model.login {
            case "open":
                ProgressView().controlSize(.small)
                title("Finish in the Google window")
                VStack(alignment: .leading, spacing: 6 * z) {
                    step(1, "Type your Gmail address and password.")
                    step(2, "If Google asks, tap Yes on your phone, or type the code it sends you.")
                    step(3, "The window closes by itself, and you are back here.")
                }
                .padding(.bottom, 8 * z)
                big("Show the Google window") { model.raise() }
                HStack(spacing: 4 * z) { small("It did not close by itself") { model.signIn("done") }; small("Cancel") { model.signIn("cancel") } }
            case "checking":
                ProgressView().controlSize(.small)
                title("Almost ready…")
                words("TopNote is checking your sign-in. This takes a few seconds.")
            case "in":
                Image(systemName: "checkmark.circle.fill").font(.system(size: 42 * z)).foregroundStyle(Color(Theme.good))
                title("You are signed in")
                words("Organize, Chat and YouTube are ready.")
                big("Start writing") { model.leaveWelcome() }
            default:
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 76 * z, height: 76 * z).accessibilityHidden(true)
                if model.loginSaid.isEmpty {
                    title("Welcome to TopNote")
                    words("Sign in to Google once, and TopNote can sort your notes, answer your questions and find your videos.")
                    big("Sign in with Google") { model.signIn("start") }
                    small("Later") { model.leaveWelcome() }
                    words("You type your password on Google's own page. TopNote never sees it.", 11)
                } else if model.loginSaid.hasPrefix("Install") {
                    title("One thing is missing")
                    words("TopNote uses Google Chrome for the AI. It is free. Install it, then come back here.")
                    big("Get Google Chrome") { NSWorkspace.shared.open(URL(string: "https://www.google.com/chrome/")!) }
                    HStack(spacing: 4 * z) { small("I have it now") { model.signIn("start") }; small("Later") { model.leaveWelcome() } }
                } else {
                    title("Not signed in yet")
                    words(model.loginSaid)
                    big("Try again") { model.signIn("start") }
                    HStack(spacing: 4 * z) { small("Use another account") { model.signIn("other") }; small("Later") { model.leaveWelcome() } }
                }
            }
        }
        .padding(24 * z)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(Theme.sheet))
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 22 * model.zoom, weight: .bold)).foregroundStyle(Color(Theme.ink)).accessibilityAddTraits(.isHeader)
    }
    private func words(_ text: String, _ size: CGFloat = 13.5) -> some View {
        Text(text).font(.system(size: size * model.zoom)).foregroundStyle(Color(Theme.soft)).multilineTextAlignment(.center).lineSpacing(3)
            .frame(maxWidth: 400 * model.zoom).fixedSize(horizontal: false, vertical: true)
    }
    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8 * model.zoom) { Text("\(number).").fontWeight(.semibold); Text(text) }
            .font(.system(size: 13.5 * model.zoom)).foregroundStyle(Color(Theme.ink))
    }
    private func big(_ name: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(name).font(.system(size: 14.5 * model.zoom, weight: .semibold)).padding(.horizontal, 10 * model.zoom) }
            .buttonStyle(Push(kind: .main, z: model.zoom * 1.2)).spot(name)
    }
    private func small(_ name: String, _ act: @escaping () -> Void) -> some View {
        Button(name, action: act).buttonStyle(Push(kind: .quiet, z: model.zoom)).spot(name)
    }
}
