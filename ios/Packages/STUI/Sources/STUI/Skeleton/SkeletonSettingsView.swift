import SwiftUI

/// Connection sheet of the phase-0 walking skeleton.
struct SkeletonSettingsView: View {
    @Bindable var model: SkeletonChatModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Proveedor", selection: $model.connection.provider) {
                        ForEach(SkeletonConnection.Provider.allCases) { provider in
                            Text(provider.title).tag(provider)
                        }
                    }
                    TextField("URL base", text: $model.connection.baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API key", text: $model.apiKey)
                } header: {
                    Text("API")
                } footer: {
                    Text("La URL base no incluye /chat/completions. La clave se guarda en el llavero de iOS.")
                }

                Section {
                    TextField("Identificador del modelo", text: $model.connection.model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    if !model.availableModels.isEmpty {
                        Menu("Elegir de la lista") {
                            ForEach(model.availableModels, id: \.self) { identifier in
                                Button(identifier) {
                                    model.connection.model = identifier
                                }
                            }
                        }
                    }

                    Button {
                        Task {
                            await model.loadModels()
                        }
                    } label: {
                        HStack {
                            Text("Cargar modelos del servidor")
                            if model.isLoadingModels {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(model.isLoadingModels)
                } header: {
                    Text("Modelo")
                } footer: {
                    if let error = model.settingsError {
                        Text(error)
                            .foregroundStyle(.red)
                    }
                }

                Section("Prompt") {
                    TextField("Prompt de sistema", text: $model.connection.systemPrompt, axis: .vertical)
                        .lineLimit(3...10)
                    Toggle("Mostrar razonamiento", isOn: $model.connection.showReasoning)
                }

                Section {
                    Text(model.dataSummary)
                        .font(.footnote)
                } header: {
                    Text("Carpeta de datos")
                } footer: {
                    Text("Está en Archivos › En mi iPhone › SillyTavern, con la misma estructura que data/default-user en el PC.")
                }
            }
            .navigationTitle("Conexión")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") {
                        dismiss()
                    }
                }
            }
            .onChange(of: model.connection.provider) { oldProvider, newProvider in
                model.providerChanged(from: oldProvider, to: newProvider)
            }
            .onDisappear {
                model.persist()
            }
        }
    }
}
