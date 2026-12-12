import AppKit
import QuickLookThumbnailing
import SwiftUI

struct FileShelfView: View {
    @ObservedObject var service: FileShelfService
    @ObservedObject var conversion: FileConversionService
    let isDropActive: Bool
    let topSafeInset: CGFloat
    @AppStorage(BangBarSettings.Key.accentColorHex) private var accentColorHex = BangBarSettings.defaultAccentColorHex
    @State private var isAirDropTargeted = false
    @State private var isConvertTargeted = false
    @State private var pendingConversion: [URL]?
    @State private var isShelfTargeted = false

    private var accentColor: Color { Color(hex: accentColorHex) }

    var body: some View {
        HStack(spacing: 12) {
            dropTiles

            if let sources = pendingConversion {
                ConversionFormatPicker(
                    sources: sources,
                    formats: conversion.formats(for: sources),
                    accentColor: accentColor,
                    onPick: { format in
                        pendingConversion = nil
                        conversion.start(sources, as: format)
                    },
                    onCancel: { pendingConversion = nil }
                )
            } else if service.files.isEmpty && conversion.jobs.isEmpty {
                emptyState
            } else {
                fileRow
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, PanelLayout.expandedHorizontalPadding)
        .padding(.top, topSafeInset)
        .padding(.bottom, PanelLayout.expandedVisibleEdgePadding)
        .contentShape(.rect)
        // Everywhere but the AirDrop and Convert tiles keeps the drop, the Keep tile included.
        .onDrop(of: FileShelfImporter.acceptedTypes, isTargeted: $isShelfTargeted) { providers in
            importDrop(providers, into: service.importsDirectory, then: service.add)
        }
        .onAppear(perform: service.pruneMissingFiles)
    }

    private var dropTiles: some View {
        VStack(spacing: 5) {
            FileShelfDropTile(
                title: "Keep",
                systemImage: "tray.and.arrow.down",
                help: "Drop files to keep them here",
                accentColor: accentColor,
                isDropActive: isDropActive,
                isTargeted: isShelfTargeted
            )

            FileShelfDropTile(
                title: "Convert",
                systemImage: "arrow.triangle.2.circlepath",
                help: "Drop images, audio or video to convert them",
                accentColor: accentColor,
                isDropActive: isDropActive,
                isTargeted: isConvertTargeted
            )
            .onDrop(of: FileShelfImporter.acceptedTypes, isTargeted: $isConvertTargeted) { providers in
                importDrop(providers, into: FileShelfService.transientImportsDirectory) { urls in
                    guard !urls.isEmpty else { return }
                    pendingConversion = urls
                }
            }

            Button(action: service.sendAllWithAirDrop) {
                FileShelfDropTile(
                    title: "AirDrop",
                    systemImage: "dot.radiowaves.left.and.right",
                    help: service.files.isEmpty ? "Drop files to send them with AirDrop" : "Send all files with AirDrop",
                    accentColor: accentColor,
                    isDropActive: isDropActive,
                    isTargeted: isAirDropTargeted
                )
            }
            .buttonStyle(ClipboardCardButtonStyle())
            .onDrop(of: FileShelfImporter.acceptedTypes, isTargeted: $isAirDropTargeted) { providers in
                importDrop(providers, into: FileShelfService.transientImportsDirectory, then: FileShelfService.sendWithAirDrop)
            }
        }
        .frame(width: 112, height: clipboardCardHeight)
    }

    private var fileRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(conversion.jobs) { job in
                    ConversionJobCard(
                        job: job,
                        accentColor: accentColor,
                        onCancel: { conversion.cancel(job) },
                        onDismiss: { conversion.dismiss(job) }
                    )
                }

                ForEach(service.files) { file in
                    let url = service.url(for: file)
                    FileShelfCard(
                        name: file.name,
                        url: url,
                        accentColor: accentColor,
                        formats: url.map { conversion.formats(for: [$0]) } ?? [],
                        onConvert: { format in url.map { conversion.start([$0], as: format) } },
                        onRemove: { service.remove(file) }
                    )
                }
            }
        }
    }

    private var emptyState: some View {
        HStack(spacing: 9) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 18, weight: .medium))
            Text("Drag files onto the notch to keep them here")
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(.white.opacity(0.4))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func importDrop(
        _ providers: [NSItemProvider],
        into directory: URL,
        then handle: @escaping @MainActor ([URL]) -> Void
    ) -> Bool {
        FileShelfImporter.importFiles(from: providers, into: directory, completion: handle)
    }
}

private struct FileShelfDropTile: View {
    let title: String
    let systemImage: String
    let help: String
    let accentColor: Color
    let isDropActive: Bool
    let isTargeted: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(isTargeted ? .white : (isDropActive ? accentColor : .white.opacity(0.62)))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if isTargeted {
                RoundedRectangle(cornerRadius: 10).fill(accentColor.opacity(0.55))
            }
        }
        .panelCardChrome(isHighlighted: isTargeted, accentColor: accentColor)
        .overlay {
            if isDropActive && !isTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(accentColor.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
        }
        .contentShape(.rect)
        .animation(.easeOut(duration: 0.12), value: isTargeted)
        .animation(.easeOut(duration: 0.12), value: isDropActive)
        .help(help)
    }
}

private struct FileShelfCard: View {
    let name: String
    let url: URL?
    let accentColor: Color
    let formats: [ConversionFormat]
    let onConvert: (ConversionFormat) -> Void
    let onRemove: () -> Void

    var body: some View {
        ShelfCardFrame(accentColor: accentColor, buttonHelp: "Remove from shelf", buttonAction: onRemove) {
            FileShelfCardLabel(name: name, url: url, accentColor: accentColor)
        }
            .onTapGesture { url.map(FileShelfService.open) }
            .onDrag {
                url.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider()
            }
            .contextMenu {
                if let url {
                    Button("Open") { FileShelfService.open(url) }
                    Button("Show in Finder") { FileShelfService.revealInFinder(url) }
                    Button("Copy") { FileShelfService.copy(url) }
                    Button("AirDrop") { FileShelfService.sendWithAirDrop([url]) }
                    if !formats.isEmpty {
                        Menu("Convert to") {
                            ForEach(formats) { format in
                                Button(format.title) { onConvert(format) }
                            }
                        }
                    }
                    Divider()
                }
                Button("Remove from Shelf", role: .destructive, action: onRemove)
            }
            .help(url?.path ?? name)
    }
}

private struct FileShelfCardLabel: View {
    let name: String
    let url: URL?
    let accentColor: Color
    @State private var thumbnail: NSImage?
    @State private var detail = ""

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                } else {
                    Color.clear
                }
            }
            .frame(width: 58, height: 58)

            VStack(spacing: 2) {
                Text(name)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)

                Text(detail)
                    .font(.system(size: 8, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accentColor.opacity(0.78))
                    .lineLimit(1)
            }
        }
        .task(id: url) {
            await loadPreview()
        }
    }

    private func loadPreview() async {
        guard let url else { return }
        thumbnail = NSWorkspace.shared.icon(forFile: url.path)
        detail = await Task.detached(priority: .utility) { Self.detail(for: url) }.value

        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 58, height: 58),
            scale: NSScreen.main?.backingScaleFactor ?? 2,
            representationTypes: .thumbnail
        )
        if let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
            thumbnail = representation.nsImage
        }
    }

    /// The size of a file, or the item count of a folder; reads the disk, so it runs off main.
    nonisolated private static func detail(for url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
        if values?.isDirectory == true, values?.isPackage != true {
            let count = (try? FileManager.default.contentsOfDirectory(atPath: url.path).count) ?? 0
            return count == 1 ? "1 item" : "\(count) items"
        }
        guard let size = values?.fileSize else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}
