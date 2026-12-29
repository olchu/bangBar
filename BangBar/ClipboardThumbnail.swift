import SwiftUI

/// Fills the space it is offered; empty until the thumbnail is read from disk.
struct ClipboardThumbnail: View {
    let item: ClipboardHistoryItem
    let service: ClipboardHistoryService
    @State private var loaded: NSImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image = loaded ?? service.cachedThumbnail(for: item) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: item.payload) {
                loaded = await service.thumbnail(for: item)
            }
    }
}
