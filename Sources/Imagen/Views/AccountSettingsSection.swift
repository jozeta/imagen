import ImagenCore
import SwiftUI

/// Settings → General → Hugging Face account: the optional token for models marked "Needs account". Save checks it
/// with Hugging Face (the only request besides downloads) and keeps it in the Keychain; Remove deletes it. The field
/// is emptied once the token is saved.
struct AccountSettingsSection: View {
    let account: HuggingFaceAccount
    @State private var tokenText = ""
    @State private var message: String?

    var body: some View {
        LGSettingsSection("Hugging Face account",
                          footer: "The token is kept in this Mac's Keychain and only sent to huggingface.co. A read "
                              + "token is enough.") {
            LGSettingsRow("Account", description: account.statusText) {
                if account.isSignedIn {
                    Button("Remove") {
                        message = account.remove()
                        tokenText = ""
                    }
                    .buttonStyle(.lg(.danger))
                    .accessibilityLabel("Remove the Hugging Face token")
                    .accessibilityHint("Deletes the token from this Mac's Keychain")
                }
            }
            LGSettingsRow(account.isSignedIn ? "Replace token" : "Access token",
                          description: "Create one on huggingface.co under Settings → Access Tokens.") {
                HStack(spacing: LadaGlass.Spacing.s) {
                    SecureField("hf_…", text: $tokenText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .disabled(account.isChecking)
                        .onSubmit(save)
                        .accessibilityLabel("Hugging Face access token")
                    if account.isChecking {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Checking the token with Hugging Face")
                    }
                    Button("Save", action: save)
                        .buttonStyle(.lg(.primary))
                        .disabled(account.isChecking || tokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("Save the Hugging Face token")
                        .accessibilityHint("Checks the token with Hugging Face, then keeps it in the Keychain")
                }
            }
            if let message {
                SettingsMessage(text: message)
                    .padding(.vertical, LadaGlass.Spacing.s)
            }
        }
    }

    private func save() {
        guard !account.isChecking else { return }
        let text = tokenText
        Task { @MainActor in
            message = await account.save(text)
            // Saved (checked or not): don't keep the token in the field.
            if account.isSignedIn, message == nil || message == HuggingFaceAccount.unreachableMessage { tokenText = "" }
        }
    }
}
