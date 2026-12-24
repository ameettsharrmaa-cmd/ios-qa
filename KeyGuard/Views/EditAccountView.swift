import SwiftUI

extension View {
    /// Shown when a change could not be written to the Keychain.
    func saveFailedAlert(_ shown: Binding<Bool>) -> some View {
        alert("Couldn't save the change", isPresented: shown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Nothing was changed. Restart your iPhone and try again.")
        }
    }
}

struct EditAccountView: View {
    @EnvironmentObject var store: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State var account: OTPAccount
    @State private var confirmDelete = false
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        VStack(spacing: 8) {
                            Monogram(text: account.title, size: 64)
                            Text(account.title).font(.headline)
                        }
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
                Section("Name") {
                    TextField("Website or app", text: $account.issuer).accessibilityIdentifier("editIssuerField")
                    TextField("Account", text: $account.label)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Details") {
                    LabeledContent("Code length", value: "\(account.digits) digits")
                    LabeledContent("Refreshes every", value: "\(account.period) seconds")
                    LabeledContent("Algorithm", value: account.algorithm.rawValue)
                    LabeledContent("Added", value: account.createdAt.formatted(date: .abbreviated, time: .omitted))
                }
                Section {
                    Button("Delete Account", role: .destructive) { confirmDelete = true }
                        .accessibilityIdentifier("deleteAccountButton")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Kit.page)
            .navigationTitle("Edit Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        account.issuer = account.issuer.trimmingCharacters(in: .whitespaces)
                        account.label = account.label.trimmingCharacters(in: .whitespaces)
                        if store.update(account) { dismiss() } else { saveFailed = true }
                    }
                    .disabled(account.issuer.trimmingCharacters(in: .whitespaces).isEmpty
                              && account.label.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("saveEditButton")
                }
            }
            .saveFailedAlert($saveFailed)
            .confirmationDialog("Delete \(account.title)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if store.delete(account) { dismiss() } else { saveFailed = true }
                }
                .accessibilityIdentifier("confirmDeleteButton")
            } message: {
                Text("This doesn't turn off two-factor authentication on the website. Make sure you can still sign in, or turn it off there first.")
            }
        }
    }
}
