import ImagenCore
import SwiftUI

/// Settings → General → Hugging Face account: the optional token for models marked "Needs account". Save checks it
/// with Hugging Face (the only request besides downloads) and keeps it in the Keychain; Remove deletes it. The field
/// is emptied once the token is saved.
struct AccountSettingsSection: View {
    let account: HuggingFaceAccount
    @State private var tokenText = ""
    @State private var message: String?
    /// Counts Save and Remove presses, so a Save overtaken by a newer one doesn't change the message.
    @State private var actions = 0

    var body: some View {
        LGSettingsSection("Hugging Face account",
                          footer: "The token is kept in this Mac's Keychain and only sent to huggingface.co. A read "
                              + "token is enough.") {
            LGSettingsRow("Account", description: account.statusText) {
                if account.isSignedIn {
                    Button("Remove", action: remove)
                    .buttonStyle(.lg(.danger))
                    .accessibilityLabel("Remove the Hugging Face token")
                    .accessibilityHint("Deletes the token from this Mac's Keychain")
                }
            }
            LGSettingsRow(account.isSignedIn ? "Replace token" : "Access token",
                          description: "Create one on huggingface.co under Settings → Access Tokens.") {
                HStack(spacing: LadaGlass.Spacing.s) {
                    SecureField("hf_…", text: $tokenText)
                        .textFieldStyle(.plain)
                        .font(LadaGlass.Typography.body)
                        .padding(.horizontal, LadaGlass.Spacing.m)
                        .padding(.vertical, LadaGlass.Spacing.s)
                        .frame(width: 160)
                        .lgSurface(cornerRadius: LadaGlass.Radius.control)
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
                        .fixedSize() // never squeezed to "Sa…" by the field and the row's label column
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

    private func remove() {
        actions += 1
        let mine = actions
        Task { @MainActor in
            let result = await account.remove()
            guard mine == actions else { return }
            message = result
            if result == nil { tokenText = "" }
        }
    }

    private func save() {
        guard !account.isChecking else { return }
        actions += 1
        let mine = actions
        let text = tokenText
        Task { @MainActor in
            let result = await account.save(text)
            guard mine == actions else { return }
            message = result
            // Saved (checked or not): don't keep the token in the field.
            if account.isSignedIn, result == nil || result == HuggingFaceAccount.unreachableMessage { tokenText = "" }
        }
    }
}
