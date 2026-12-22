import SwiftUI

/// Optional: dropping links covers most people. This lists the whole library, which
/// Spotify only allows for an app registered to the listener.
struct SpotifySetup: View {
    var done: () -> Void
    @State private var busy = false
    @State private var problem: String?
    @State private var connected = SpotifyWeb.isConnected

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if connected {
                Label("Your Spotify library is connected.", systemImage: "checkmark.circle.fill").font(.headline)
                Button("Disconnect") { Task { await SpotifyWeb.shared.disconnect(); connected = false; done() } }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text("You may not need this").font(.headline)
                    Text("Drag any playlist, album or song from Spotify onto the player and it is added. Connect only if you want every playlist and album listed. It takes about two minutes and needs Premium.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                step(1, "Create your own Spotify app", "Any name and description will do. Paste the address Clickwheel copied for you under Redirect URIs, tick Web API, and save.") {
                    Button("Copy Address and Open Spotify") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(SpotifyWeb.redirect, forType: .string)
                        NSWorkspace.shared.open(URL(string: "https://developer.spotify.com/dashboard/create")!)
                    }
                }
                step(2, "Copy its Client ID, then paste it here", "It is on the page you land on after saving. Your browser then asks you to agree, and that is it.") {
                    HStack(spacing: 10) {
                        PasteButton(payloadType: String.self) { texts in Task { @MainActor in connect(texts.joined()) } }.disabled(busy)
                        if busy { ProgressView().controlSize(.small); Text("Waiting for you to agree in the browser").foregroundStyle(.secondary) }
                    }
                }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(24).frame(width: 460, alignment: .leading)
    }
    private func step(_ n: Int, _ title: String, _ detail: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)").font(.headline).monospacedDigit().foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                control().padding(.top, 4)
            }
        }
    }
    private func connect(_ pasted: String) {
        guard let id = SpotifyWeb.clientID(in: pasted) else {
            problem = pasted.contains("127.0.0.1") ? "That is the address for step 1. Copy the Client ID from Spotify's page first."
                                                   : "That is not a Client ID. It is 32 letters and digits, shown on your app's page."
            return
        }
        busy = true; problem = nil
        Task {
            do { try await SpotifyWeb.shared.connect(clientID: id); connected = true; done() }
            catch PodError.message(let m) { problem = m }
            catch { problem = error.localizedDescription }
            busy = false
        }
    }
}
