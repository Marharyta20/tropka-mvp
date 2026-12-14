import SwiftUI

/// Three short screens between signing up and the app: who you are, where you
/// are based, what you are into.
///
/// It exists because a fresh profile used to be a blank avatar and nothing else.
/// Every step can be skipped; nothing here is worth blocking somebody over.
struct OnboardingView: View {
    @StateObject private var vm = OnboardingViewModel()
    @State private var step = 0
    @State private var showCountryPicker = false

    private let lastStep = 2

    /// Called once the profile has been written, or skipped.
    var onFinish: () -> Void

    var body: some View {
        ZStack {
            Color.tropkaGradient.ignoresSafeArea()

            VStack(spacing: 0) {
                header

                TabView(selection: $step) {
                    identityStep.tag(0)
                    basedStep.tag(1)
                    tasteStep.tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                footer
            }
        }
        .task { await vm.load() }
        .alert("Couldn't save", isPresented: Binding(
            get: { vm.errorMessage != nil },
            set: { _ in vm.errorMessage = nil })
        ) { Button("OK", role: .cancel) { } } message: {
            Text(vm.errorMessage ?? "")
        }
    }

    // MARK: - Chrome

    private var header: some View {
        HStack {
            // Dots rather than a percentage: the honest signal here is
            // "this is short", not "you are 33% done".
            HStack(spacing: 6) {
                ForEach(0...lastStep, id: \.self) { index in
                    Capsule()
                        .fill(index == step ? Color.tropkaBlue : Color.primary.opacity(0.15))
                        .frame(width: index == step ? 22 : 8, height: 8)
                        .animation(.easeInOut(duration: 0.2), value: step)
                }
            }

            Spacer()

            Button("Skip") {
                Task {
                    guard await vm.skip() else { return }
                    onFinish()
                }
            }
            .font(.subheadline)
            .foregroundColor(.secondary)
            .disabled(vm.isSaving)
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Button {
                if step < lastStep {
                    withAnimation { step += 1 }
                } else {
                    Task {
                        guard await vm.finish() else { return }
                        onFinish()
                    }
                }
            } label: {
                if vm.isSaving {
                    ProgressView().tint(.white)
                } else {
                    Text(step < lastStep ? "Continue" : "Start exploring")
                }
            }
            .buttonStyle(TropkaButtonStyle(isEnabled: vm.canFinish && !vm.isSaving))
            .disabled(!vm.canFinish || vm.isSaving)

            if step > 0 {
                Button("Back") { withAnimation { step -= 1 } }
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
    }

    // MARK: - Step 1

    private var identityStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                title("How should we call you?",
                      subtitle: "This is what people see on the routes and reviews you publish.")

                VStack(alignment: .leading, spacing: 10) {
                    Text("PICK AN AVATAR")
                        .font(.caption2)
                        .foregroundColor(.secondary)

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4),
                              spacing: 12) {
                        ForEach(Avatar.presets) { preset in
                            Button {
                                vm.avatar = preset
                            } label: {
                                AvatarView(stored: preset.storedValue, size: 64)
                                    .overlay(
                                        Circle().strokeBorder(
                                            vm.avatar == preset ? Color.tropkaBlue : .clear,
                                            lineWidth: 3
                                        )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                TropkaField(title: "NAME", icon: "person") {
                    TextField("", text: $vm.displayName, prompt: .hint("Anna"))
                        .textInputAutocapitalization(.words)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
        }
    }

    // MARK: - Step 2

    /// Optional, and nothing is preselected: the phone's region is offered as
    /// one tap, and Continue with nothing picked simply leaves it unanswered.
    private var basedStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                title("Where are you based?",
                      subtitle: "Just the country. It helps us decide which cities to add next. You can skip it and change it later in Settings.")

                VStack(spacing: 10) {
                    if let suggested = Country.suggested {
                        countryOption(suggested)
                    }
                    if let code = vm.country, code != Country.suggested?.code,
                       let name = Country.name(for: code) {
                        countryOption(.init(code: code, name: name))
                    }

                    Button { showCountryPicker = true } label: {
                        HStack {
                            Image(systemName: "magnifyingglass")
                            Text(Country.suggested == nil ? "Choose a country" : "Somewhere else")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color(.systemBackground)))
                        .foregroundColor(.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
        }
        .sheet(isPresented: $showCountryPicker) {
            CountryPickerSheet(selection: $vm.country)
        }
    }

    /// Tapping the selected country again clears it.
    private func countryOption(_ entry: Country.Entry) -> some View {
        let selected = vm.country == entry.code
        return Button {
            vm.country = selected ? nil : entry.code
        } label: {
            HStack(spacing: 12) {
                Text(entry.flag).font(.title3)
                Text(entry.name).font(.body.weight(.medium))
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(selected ? Color.tropkaBlue : Color.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(.systemBackground)))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(selected ? Color.tropkaBlue : .clear, lineWidth: 2)
            )
            .foregroundColor(.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 3

    private var tasteStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                title("What are you into?",
                      subtitle: "We'll put these first on Explore and on the map. Nothing gets hidden.")

                VStack(alignment: .leading, spacing: 10) {
                    Text("PICK AS MANY AS YOU LIKE")
                        .font(.caption2)
                        .foregroundColor(.secondary)

                    FlowLayout(spacing: 8) {
                        ForEach(vm.categories) { entry in
                            chip(entry.category.displayName,
                                 icon: entry.category.icon,
                                 selected: vm.interests.contains(entry.category)) {
                                if vm.interests.contains(entry.category) {
                                    vm.interests.remove(entry.category)
                                } else {
                                    vm.interests.insert(entry.category)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 24)
        }
    }

    // MARK: - Pieces

    private func title(_ text: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
            Text(subtitle)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chip(_ label: String,
                      icon: String? = nil,
                      selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.caption) }
                Text(label).font(.subheadline)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                Capsule().fill(selected ? Color.tropkaBlue : Color(.systemBackground))
            )
            .foregroundColor(selected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}
