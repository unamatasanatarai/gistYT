import SwiftUI

public struct SettingsSheet: View {
    @ObservedObject var settings = SettingsStore.shared
    @Environment(\.presentationMode) var presentationMode

    @State private var customModelInput: String = ""
    @State private var isFetchingModels: Bool = false
    @State private var modelStatusMessage: String? = nil
    @State private var modelStatusIsError: Bool = false

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Settings")
                .font(.headline)

            TabView {
                generalTab
                    .tabItem {
                        Label("General", systemImage: "gearshape")
                    }

                modelsTab
                    .tabItem {
                        Label("Models", systemImage: "cpu")
                    }

                youtubeTab
                    .tabItem {
                        Label("YouTube", systemImage: "play.rectangle")
                    }
            }

            HStack {
                Spacer()
                Button("Done") {
                    presentationMode.wrappedValue.dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540, height: 500)
        .background(
            Button(action: { presentationMode.wrappedValue.dismiss() }) {
                EmptyView()
            }
            .keyboardShortcut(.cancelAction)
            .opacity(0)
        )
    }

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Google Gemini API Key:")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                SecureField("Enter GEMINI_API_KEY", text: $settings.apiKey)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                HStack {
                    Text("Stored locally in application preferences.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Link("Get an API key ↗", destination: URL(string: "https://aistudio.google.com/apikey")!)
                        .font(.caption)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Saved Files Base Directory:")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                HStack {
                    TextField("Base Directory", text: $settings.saveDirectoryPath)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                    Button("Choose...") {
                        selectFolder()
                    }
                }
                Text("Summaries are saved to base/summaries, transcripts to base/transcriptions.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(16)
    }

    private var modelsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Priority Order (Drag to Reorder):")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Spacer()
                if isFetchingModels {
                    ProgressView()
                        .scaleEffect(0.6)
                        .frame(width: 16, height: 16)
                }
                Button("Fetch Available") {
                    fetchAvailableModels()
                }
                .disabled(isFetchingModels || settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Reset") {
                    settings.resetModelsToDefault()
                    modelStatusMessage = "Reset to default models."
                    modelStatusIsError = false
                }
            }

            List {
                ForEach(settings.knownModels, id: \.self) { model in
                    HStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Toggle(
                            isOn: Binding(
                                get: { settings.isModelSelected(model) },
                                set: { _ in settings.toggleModel(model) }
                            )
                        ) {
                            Text(model)
                                .font(.system(.body, design: .monospaced))
                        }
                        .toggleStyle(CheckboxToggleStyle())
                        .disabled(settings.isModelSelected(model) && settings.selectedModels.count <= 1)

                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
                .onMove(perform: settings.moveModels)
            }
            .listStyle(PlainListStyle())
            .cornerRadius(6)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color(NSColor.separatorColor), lineWidth: 1)
            )

            HStack {
                TextField("Add custom model (e.g. gemini-2.5-flash)", text: $customModelInput, onCommit: addCustomModel)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                Button("Add", action: addCustomModel)
                    .disabled(customModelInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let msg = modelStatusMessage {
                HStack(spacing: 8) {
                    Text(msg)
                        .font(.caption)
                        .foregroundColor(modelStatusIsError ? .red : .secondary)
                        .textSelection(.enabled)
                    if modelStatusIsError {
                        Spacer()
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(msg, forType: .string)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Copy error message")
                    }
                }
            }

            Text("Only checked models are tried, from top to bottom. Use Fetch Available to filter to models your API key supports.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(16)
    }

    private var youtubeTab: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Browser Cookies (Bypass Bot Verification):")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Picker("", selection: $settings.browserCookies) {
                    Text("None (Default)").tag("none")
                    Text("Chrome").tag("chrome")
                    Text("Brave").tag("brave")
                    Text("Safari").tag("safari")
                    Text("Firefox").tag("firefox")
                    Text("Edge").tag("edge")
                }
                .pickerStyle(MenuPickerStyle())
                .frame(width: 180)

                Text("If YouTube shows 'Sign in to confirm you're not a bot', select your browser to borrow your active login session.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Preferred Caption Languages:")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                TextField("e.g. en or pl,en", text: $settings.languagePreferences)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                Text("Comma-separated list in priority order. Defaults to English first.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(16)
    }

    private func addCustomModel() {
        let trimmed = customModelInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        settings.addCustomModel(trimmed)
        customModelInput = ""
        modelStatusMessage = "Added \(trimmed)."
        modelStatusIsError = false
    }

    private func fetchAvailableModels() {
        let key = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        isFetchingModels = true
        modelStatusMessage = nil
        modelStatusIsError = false

        Task {
            do {
                let models = try await GeminiService.shared.fetchAvailableModels(apiKey: key)
                await MainActor.run {
                    isFetchingModels = false
                    if models.isEmpty {
                        modelStatusMessage = "No generateContent Gemini models returned for this key."
                        modelStatusIsError = true
                    } else {
                        settings.applyFetchedModels(models)
                        modelStatusMessage = "Found \(models.count) available models."
                        modelStatusIsError = false
                    }
                }
            } catch {
                await MainActor.run {
                    isFetchingModels = false
                    modelStatusMessage = error.localizedDescription
                    modelStatusIsError = true
                }
            }
        }
    }

    private func selectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Select Folder"

        if panel.runModal() == .OK, let url = panel.url {
            settings.saveDirectoryPath = url.path
        }
    }
}
