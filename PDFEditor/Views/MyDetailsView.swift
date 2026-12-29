import SwiftUI

/// The details forms are filled with. Saved on this iPhone only.
struct MyDetailsView: View {
    /// Called with what was saved.
    var onSave: (MyDetails) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var details = AutoFill.load()

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    field("First name", \.firstName, id: "detail-firstName", content: .givenName)
                    field("Last name", \.lastName, id: "detail-lastName", content: .familyName)
                    field("Date of birth", \.birthDate, id: "detail-birthDate")
                }
                Section("Contact") {
                    field("Email", \.email, id: "detail-email", content: .emailAddress, keyboard: .emailAddress)
                    field("Phone", \.phone, id: "detail-phone", content: .telephoneNumber, keyboard: .phonePad)
                }
                Section("Address") {
                    field("Street address", \.street, id: "detail-street", content: .streetAddressLine1)
                    field("City", \.city, id: "detail-city", content: .addressCity)
                    field("State", \.state, id: "detail-state", content: .addressState)
                    field("ZIP or postal code", \.zip, id: "detail-zip", content: .postalCode)
                    field("Country", \.country, id: "detail-country", content: .countryName)
                }
                Section {
                    field("Company", \.company, id: "detail-company", content: .organizationName)
                } header: {
                    Text("Work")
                } footer: {
                    Text("These details are kept on this iPhone and are not sent anywhere.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("My Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        AutoFill.save(details)
                        onSave(details)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("saveDetailsButton")
                }
            }
        }
    }

    private func field(_ title: String, _ path: WritableKeyPath<MyDetails, String>, id: String,
                       content: UITextContentType? = nil, keyboard: UIKeyboardType = .default) -> some View {
        TextField(title, text: Binding(get: { details[keyPath: path] }, set: { details[keyPath: path] = $0 }))
            .textContentType(content)
            .keyboardType(keyboard)
            .autocorrectionDisabled()
            .listRowBackground(Kit.card)
            .accessibilityIdentifier(id)
    }
}
