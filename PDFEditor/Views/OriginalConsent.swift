import SwiftUI

extension OriginalFiles.PasswordChange {
    /// What the question about the original has to mention besides the changes.
    var warning: String {
        switch self {
        case .added: return " It would then need the password too, and can't be opened if you forget it."
        case .removed: return " It would then open without a password."
        }
    }
}

extension View {
    /// Asks once per document whether the file outside the app may be changed too.
    func askAboutOriginal(_ isPresented: Binding<Bool>, name: String, passwordChange: OriginalFiles.PasswordChange?,
                          answer: @escaping (Bool) -> Void) -> some View {
        alert("Update the original file too?", isPresented: isPresented) {
            Button("Update Original") { answer(true) }
            Button("Don't Change It", role: .cancel) { answer(false) }
        } message: {
            Text("Your changes are saved in the app. Should \u{201C}\(name)\u{201D}, the file outside the app, get this and later changes as well?\(passwordChange?.warning ?? "") You can switch this in the menu at any time.")
        }
    }
}

extension OriginalFiles.Outcome {
    /// What to tell the user when the original didn't get the changes.
    var problem: String? {
        switch self {
        case .updated: return nil
        case .changedElsewhere: return "Original not updated: it was changed elsewhere"
        case .unavailable: return "Original not updated: it can't be reached"
        }
    }
}
