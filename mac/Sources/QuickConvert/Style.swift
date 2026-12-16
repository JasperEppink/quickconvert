import SwiftUI

// Colours and building blocks matching design/index.html (macOS Tahoe style).

extension Color {
    static let fill = Color.primary.opacity(0.045)
    static let fill2 = Color.primary.opacity(0.08)
    static let line = Color.primary.opacity(0.08)
    static let secondaryText = Color.primary.opacity(0.62)
    static let tertiaryText = Color.primary.opacity(0.42)
    static let good = Color(nsColor: .systemGreen)
    static let warn = Color(nsColor: .systemOrange)
}

/// Translucent glass behind a panel: Liquid Glass on macOS 26, a material before that.
struct GlassBackground: ViewModifier {
    let shape: AnyShape

    /// `QC_NO_GLASS=1` uses the pre-Tahoe material (for snapshots).
    private static let noGlass = ProcessInfo.processInfo.environment["QC_NO_GLASS"] != nil
    /// `QC_SNAPSHOT_CLEAR=1` leaves the background out (see Snapshots).
    private static let clear = ProcessInfo.processInfo.environment["QC_SNAPSHOT_CLEAR"] != nil

    func body(content: Content) -> some View {
        if Self.clear {
            content
        } else if #available(macOS 26, *), !Self.noGlass {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(VisualEffect().clipShape(shape))
                .overlay(shape.stroke(Color.white.opacity(0.25), lineWidth: 0.5))
        }
    }
}

extension View {
    func glass<S: Shape>(_ shape: S) -> some View {
        modifier(GlassBackground(shape: AnyShape(shape)))
    }

    /// The light card style of design's `--glass2` tiles.
    func card(_ radius: CGFloat = 14, selected: Bool = false) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.line, lineWidth: selected ? 2 : 0.5)
        )
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// The rounded blue-violet app icon from the design.
struct AppIcon: View {
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(
                colors: [Color(red: 0.35, green: 0.78, blue: 0.98), Color(red: 0.23, green: 0.44, blue: 0.97), Color(red: 0.42, green: 0.30, blue: 0.96)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .overlay(
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.white)
            )
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
    }
}

/// Round icon button (the design's `.ib`).
struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.secondaryText)
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(HoverCircleStyle())
        .help(help)
    }
}

struct HoverCircleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(configuration.isPressed ? Color.fill2 : Color.clear))
    }
}

/// Capsule segmented control (`.seg`).
struct Segmented: View {
    let items: [String]
    let selected: Int
    let onSelect: (Int) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, title in
                Button { onSelect(i) } label: {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(i == selected ? Color.primary : Color.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background {
                            if i == selected {
                                Capsule().fill(scheme == .dark ? Color.white.opacity(0.2) : Color.white)
                                    .shadow(color: .black.opacity(0.14), radius: 1.5, y: 1)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.fill2))
    }
}

/// Small grey capsule button (`.btn-s`).
struct SmallButton: View {
    let title: String
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.fill2))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Selectable chip (`.chip`).
struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .background(Capsule().fill(selected ? Color.accentColor : Color.fill2))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Green or orange percentage (`.pill`).
struct Pill: View {
    let text: String
    let good: Bool

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(good ? Color.good : Color.warn)
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .background(Capsule().fill((good ? Color.good : Color.warn).opacity(0.16)))
    }
}

/// The big blue button with its shortcut hint (`.btn-p`).
struct PrimaryButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13.5, weight: .semibold))
                Text("⌘↩").font(.system(size: 11, weight: .medium)).opacity(0.75)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Capsule().fill(Color.accentColor))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .keyboardShortcut(.return, modifiers: .command)
    }
}

/// Progress capsule (`.prog`).
struct ProgressCapsule: View {
    let fraction: Double
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                GeometryReader { geo in
                    Capsule().fill(Color.fill2)
                    Capsule().fill(Color.accentColor.opacity(0.22))
                        .frame(width: max(38, geo.size.width * fraction))
                        .animation(.linear(duration: 0.1), value: fraction)
                }
                Text("Working… \(Int((fraction * 100).rounded()))%")
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
            }
            .frame(height: 38)
            IconButton(symbol: "xmark", help: L("Cancel")) { onCancel() }
                .keyboardShortcut(.cancelAction)
        }
    }
}

/// A file thumbnail, or a symbol while it loads.
struct Thumb: View {
    let image: NSImage?
    let kind: Kind
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
            } else {
                Image(systemName: kind.symbol)
                    .font(.system(size: size * 0.45))
                    .foregroundStyle(Color.secondaryText)
            }
        }
        .frame(width: size, height: size)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.tertiaryText)
            .padding(.horizontal, 4)
            .padding(.top, 2)
    }
}
