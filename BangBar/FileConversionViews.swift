import SwiftUI

/// Shown in place of the shelf's file row after files are dropped on Convert.
struct ConversionFormatPicker: View {
    let sources: [URL]
    let formats: [ConversionFormat]
    let accentColor: Color
    let onPick: (ConversionFormat) -> Void
    let onCancel: () -> Void

    private var title: String {
        guard !formats.isEmpty else {
            if Set(sources.map(ConversionKind.of)).count > 1 { return "These files cannot be converted together" }
            return sources.count == 1 ? "This file cannot be converted" : "These files cannot be converted"
        }
        if sources.count == 1 { return "Convert \(sources[0].lastPathComponent)" }
        let kind = ConversionKind.of(sources[0])?.pluralTitle ?? "files"
        return "Convert \(sources.count) \(kind)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Button("Cancel", action: onCancel)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.56))
                    .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [GridItem(.fixed(30)), GridItem(.fixed(30))], spacing: 8) {
                    ForEach(formats) { format in
                        Button { onPick(format) } label: {
                            Text(format.title)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.86))
                                .padding(.horizontal, 12)
                                .frame(minWidth: 64)
                                .frame(height: 30)
                                .panelCardChrome(isHighlighted: false, accentColor: accentColor)
                        }
                        .buttonStyle(ClipboardCardButtonStyle())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 4)
    }
}

/// A running or failed conversion, at the start of the shelf's file row.
struct ConversionJobCard: View {
    @ObservedObject var job: FileConversionService.Job
    let accentColor: Color
    let onCancel: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        ShelfCardFrame(
            accentColor: accentColor,
            buttonHelp: job.failure == nil ? "Cancel conversion" : "Dismiss",
            buttonAction: job.failure == nil ? onCancel : onDismiss
        ) {
            VStack(spacing: 5) {
                Image(systemName: job.failure == nil ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accentColor)
                    .frame(height: 24)

                Text(job.sourceName)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text("→ \(job.format.title)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accentColor.opacity(0.85))

                if let failure = job.failure {
                    Text(failure)
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ProgressLine(progress: job.progress, accentColor: accentColor)
                        .padding(.top, 4)
                }
            }
        }
        .help(job.failure ?? "Converting \(job.sourceName) to \(job.format.title)")
    }
}
