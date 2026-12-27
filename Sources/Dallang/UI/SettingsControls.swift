import SwiftUI

/// Toggle with a one-line grey explanation, for what needs a permission or care.
struct DetailToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    init(_ title: String, detail: String, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                SettingsNote(detail)
            }
        }
    }
}

/// Small grey explanation.
struct SettingsNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A few choices side by side; the highlight slides to the chosen one.
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(name: String, value: Value, hint: String)]
    @Namespace private var highlight

    init(_ title: String, selection: Binding<Value>, options: [(name: String, value: Value, hint: String)]) {
        self.title = title
        self._selection = selection
        self.options = options
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                ForEach(options.indices, id: \.self) { index in
                    choice(options[index].name, options[index].value, options[index].hint)
                }
            }
            .padding(2)
            .background(Capsule().fill(Color.white.opacity(0.1)))
            .animation(SettingsMotion.bounce, value: selection)
        }
    }

    private func choice(_ name: String, _ value: Value, _ hint: String) -> some View {
        let chosen = value == selection
        return Button { selection = value } label: {
            Text(name)
                .font(.system(size: 11.5, weight: chosen ? .semibold : .regular))
                .foregroundStyle(.white.opacity(chosen ? 1 : 0.6))
                .padding(.horizontal, 10)
                .padding(.vertical, 3.5)
                .background {
                    if chosen {
                        Capsule()
                            .fill(Color.white.opacity(0.22))
                            .matchedGeometryEffect(id: "choice", in: highlight)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(SettingsTabStyle())
        .notchHelp(hint)
        .accessibilityLabel("\(title), \(name)")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A row that opens in place, inside its card. `accessory` stays beside the
/// arrow and keeps its own clicks.
struct FoldRow<Title: View, Accessory: View, Content: View>: View {
    @Binding var isOpen: Bool
    private let title: Title
    private let accessory: Accessory
    private let content: Content

    init(isOpen: Binding<Bool>, @ViewBuilder title: () -> Title, @ViewBuilder accessory: () -> Accessory,
         @ViewBuilder content: () -> Content) {
        self._isOpen = isOpen
        self.title = title()
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button(action: toggle) {
                    title
                        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "펼쳐짐" : "접힘")
                accessory
                Button(action: toggle) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SettingsTabStyle())
                .accessibilityHidden(true)
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 10) { content }
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .clipped()
    }

    private func toggle() {
        withAnimation(SettingsMotion.bounce) { isOpen.toggle() }
    }
}

extension FoldRow where Title == Text, Accessory == EmptyView {
    init(_ title: String, isOpen: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.init(isOpen: isOpen, title: { Text(title) }, accessory: { EmptyView() }, content: content)
    }
}

/// Asks once more, right where the button was pressed.
struct InlineConfirm: View {
    let text: String
    let action: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("취소", action: onCancel)
                Button(action, action: onConfirm)
                    .buttonStyle(SettingsButtonStyle(prominent: true))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(.opacity.combined(with: .offset(y: -6)))
    }
}

/// Orange line for something that keeps a feature from working, with the way to fix it.
struct WarningRow: View {
    @EnvironmentObject private var vm: NotchViewModel
    let text: String
    var button: String?
    /// The fix opens another window, which the open notch would cover.
    var leavesNotch = true
    var action: () -> Void = {}

    init(text: String, button: String? = nil, leavesNotch: Bool = true, action: @escaping () -> Void = {}) {
        self.text = text
        self.button = button
        self.leavesNotch = leavesNotch
        self.action = action
    }

    var body: some View {
        HStack(spacing: 8) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let button {
                Button(button) {
                    if leavesNotch { vm.close() }
                    action()
                }
            }
        }
    }
}
