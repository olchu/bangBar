import SwiftUI

/// The theme presets in Settings › Appearance, each a small notch panel drawn in its material, accent and outline.
struct ThemePresetPicker: View {
    let selectedPreset: ThemePreset?
    let selectionColor: Color
    let onSelect: (ThemePreset) -> Void

    var body: some View {
        HStack(spacing: 12) {
            ForEach(ThemePreset.all) { preset in
                let isSelected = preset == selectedPreset
                Button { onSelect(preset) } label: {
                    VStack(spacing: 7) {
                        ThemePresetPreview(preset: preset)
                            .frame(width: 104, height: 58)
                            .clipShape(.rect(cornerRadius: 9))
                            .overlay {
                                RoundedRectangle(cornerRadius: 9)
                                    .stroke(isSelected ? selectionColor : Color.white.opacity(0.12), lineWidth: isSelected ? 2 : 1)
                            }
                        Text(preset.title)
                            .font(SettingsTheme.descriptionFont)
                            .foregroundStyle(isSelected ? SettingsTheme.primaryText : SettingsTheme.secondaryText)
                    }
                }
                .buttonStyle(.plain)
                .help("\(preset.title): \(preset.material.title)\(preset.glowingOutline ? ", glowing outline" : "")")
            }
        }
    }
}

private struct ThemePresetPreview: View {
    let preset: ThemePreset

    /// The artwork preset has no single accent; a hue sweep stands for "whatever the cover is".
    private var accentColors: [Color] {
        preset.accentFollowsArtwork ? [.pink, .orange, .cyan] : [Color(hex: preset.accentHex ?? BangBarSettings.defaultAccentColorHex)]
    }

    private var accentFill: LinearGradient {
        LinearGradient(colors: accentColors, startPoint: .leading, endPoint: .trailing)
    }

    private var materialFill: Color {
        switch preset.material {
        case .black: .black
        case .graphite: PanelMaterial.graphiteColor
        case .liquidGlass: Color(white: 0.1).opacity(0.62)
        }
    }

    var body: some View {
        let panel = NotchPanelShape(topRadius: 6, bottomRadius: 9, topEarInset: 6)
        var outline = panel
        outline.closesTop = false

        return ZStack(alignment: .top) {
            // A desktop behind the panel, so Liquid Glass reads as translucent.
            LinearGradient(colors: [Color(hex: "#3A4E8C"), Color(hex: "#7A4A8E"), Color(hex: "#C46A5A")],
                           startPoint: .topLeading, endPoint: .bottomTrailing)

            panel
                .fill(materialFill)
                .overlay(alignment: .top) {
                    if preset.material.hasNotchStrip {
                        Color.black.frame(height: 7)
                    }
                }
                .clipShape(panel)
                .overlay {
                    if preset.glowingOutline {
                        outline
                            .stroke(accentFill, lineWidth: 1.5)
                            .shadow(color: accentColors[accentColors.count / 2], radius: 3)
                    }
                }
                .overlay { miniWidget.padding(.top, 10) }
                .frame(width: 88, height: 44)
        }
    }

    private var miniWidget: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2.5)
                .fill(preset.accentFollowsArtwork ? AnyShapeStyle(accentFill) : AnyShapeStyle(Color.white.opacity(0.22)))
                .frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 4) {
                Capsule().fill(Color.white.opacity(0.55)).frame(width: 30, height: 3)
                Capsule().fill(accentFill).frame(width: 40, height: 3)
            }
        }
    }
}
