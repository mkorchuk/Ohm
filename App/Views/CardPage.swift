import OhmKit
import SwiftUI

// The pieces of Settings and the pages under it, in the same card style as the plug screen.

/// A scrolling column of cards with a title in the navigation bar.
struct CardPage<Content: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) { content }
                .padding(20)
                .frame(maxWidth: .infinity)
        }
        .background(palette.background.ignoresSafeArea())
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// Heading over a group of cards.
struct CardHeading: View {
    @Environment(\.palette) private var palette
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(palette.secondary)
            .padding(.top, 18)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A card that leads somewhere: icon, title, a short state, and a chevron.
struct CardRow<Trailing: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    var detail: String?
    let systemImage: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        Card(radius: 24, padding: 20) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 24)
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.text)
                Spacer()
                Group {
                    if let detail { Text(detail).foregroundStyle(palette.secondary) }
                    trailing
                }
                .font(.system(size: 16, weight: .medium))
                .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.secondary.opacity(0.6))
            }
        }
        .contentShape(Rectangle())
    }
}

extension CardRow where Trailing == EmptyView {
    init(title: String, detail: String? = nil, systemImage: String) {
        self.init(title: title, detail: detail, systemImage: systemImage) { EmptyView() }
    }
}

/// What a connection is doing right now: icon tile, name and one line of state.
struct StatusCard: View {
    enum State { case good, busy, bad, off }

    @Environment(\.palette) private var palette
    let title: String
    let detail: String
    let systemImage: String
    let state: State
    var showsChevron = false

    var body: some View {
        let (tint, soft): (Color, Color) = switch state {
        case .good: (palette.success, palette.successSoft)
        case .bad: (palette.warning, palette.warningSoft)
        case .busy, .off: (palette.accent, palette.accentSoft)
        }
        Card {
            HStack(spacing: 16) {
                Image(systemName: systemImage)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 52, height: 52)
                    .background(soft, in: .rect(cornerRadius: 18))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Text(detail)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.secondary)
                }
                Spacer(minLength: 0)
                if state == .busy {
                    ProgressView().controlSize(.small)
                } else if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.secondary.opacity(0.6))
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A card that opens in place, for what few people need.
struct DisclosureCard<Content: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    @ViewBuilder var content: Content

    @State private var isOpen = false

    var body: some View {
        Card(radius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    withAnimation(.snappy) { isOpen.toggle() }
                } label: {
                    HStack {
                        Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.text)
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.secondary.opacity(0.6))
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
                if isOpen {
                    content
                        .font(.system(size: 15))
                        .foregroundStyle(palette.secondary)
                        .transition(.opacity)
                }
            }
        }
    }
}

/// A name and its value inside a `DisclosureCard`.
struct DetailLine: View {
    @Environment(\.palette) private var palette
    let name: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name)
            Spacer()
            Text(value)
                .foregroundStyle(palette.text)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}

/// Full-width text button on a card, e.g. "Unlink".
struct CardButton: View {
    @Environment(\.palette) private var palette
    let title: String
    var role: ButtonRole?
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Card(radius: 24, padding: 20) {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(role == .destructive ? Color.red : palette.accent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Address and token, typed by hand. The Mac shows it directly; the iPhone keeps it behind "Enter manually".
struct ManualEntry<Help: View>: View {
    @Environment(\.palette) private var palette
    @Binding var address: String
    @Binding var token: String
    let addressPrompt: String
    let action: String
    let canSubmit: Bool
    var isBusy = false
    var problem: Problem?
    let submit: () -> Void
    @ViewBuilder var help: Help

    var body: some View {
        Card(radius: 24, padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                TextField("Address", text: $address, prompt: placeholder(addressPrompt))
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .accessibilityLabel("Address")
                Divider()
                SecureField("Access token", text: $token, prompt: placeholder("Access token"))
                    .onSubmit { if canSubmit, !isBusy { submit() } }
                    .accessibilityLabel("Access token")
            }
            .textFieldStyle(.plain)
            .font(.system(size: 16))
            .foregroundStyle(palette.text)
        }
        if let problem { ProblemCard(problem: problem) }
        Button(action: submit) {
            Group {
                if isBusy { ProgressView() } else { Text(action) }
            }
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(canSubmit ? palette.onAccent : palette.secondary)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(canSubmit ? palette.accent : palette.muted, in: .capsule)
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit || isBusy)
        .padding(.vertical, 6)
        DisclosureCard(title: "Where do I find these?") { help }
    }

    /// Needs its own color: on the Mac it otherwise takes the typed text's, and looks filled in.
    private func placeholder(_ text: String) -> Text {
        Text(verbatim: text).foregroundStyle(palette.secondary.opacity(0.6))
    }
}
