import Agent44
import SwiftUI

/// Every screen the SDK opens, and signing in and out.
struct ContentView: View {
    @ObservedObject private var state = Agent44State.shared
    @State private var userId = ""
    @State private var email = ""
    @State private var status = ""

    var body: some View {
        NavigationView {
            List {
                Section("Screens") {
                    Button("Open the chat") { Agent44.openChat() }
                    Button("Messenger") { Agent44.showMessenger() }
                    Button("New conversation") { Agent44.showNewConversation(message: "I have a question about…") }
                    Button("Help center") { Agent44.showHelpCenter() }
                    Button("Search help") { Agent44.showHelpSearch() }
                    Button("Ask AI") { Agent44.showAskAi() }
                    Button("What's new") { Agent44.showChangelog() }
                }
                Section("Chat") {
                    Button("Show a picker in the chat") {
                        Agent44.showMessage(.picker(PickerContent(id: "topic", text: "What is it about?", choices: [
                            PickerChoice(value: "billing", label: "Billing", icon: "💳"),
                            PickerChoice(value: "bug", label: "Something isn't working", icon: "🐞"),
                        ])))
                    }
                    Button("Run the onboarding workflow") { run { try await Agent44.runWorkflow("onboarding") } }
                    Button("Check in-app messages again") { Task { await Agent44.checkInAppMessages(force: true) } }
                    HStack {
                        Text("Unread")
                        Spacer()
                        Text("\(state.unreadCount)").foregroundColor(.secondary)
                    }
                }
                Section("User") {
                    TextField("User id", text: $userId).textInputAutocapitalization(.never).disableAutocorrection(true)
                    TextField("Email", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                    Button("Identify") { run { try await Agent44.identify(userId: userId, email: email.isEmpty ? nil : email) } }
                    Button("Tag as beta") { run { try await Agent44.setSegments(["beta"]) } }
                    Button("Log an event") { run { try await Agent44.trackEvent("Opened the example", color: .green) } }
                    Button("Log out") { Task { await Agent44.logout(); status = "Signed out" } }
                    if !status.isEmpty { Text(status).font(.footnote).foregroundColor(.secondary) }
                }
                Section("Embedded") {
                    NavigationLink("Help center in a tab") { Agent44.embedded(.helpCenter).navigationBarTitleDisplayMode(.inline) }
                }
            }
            .navigationTitle("agent44")
        }
        .navigationViewStyle(.stack)
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            do {
                try await work()
                status = "Done"
            } catch {
                status = "\(error)"
            }
        }
    }
}
