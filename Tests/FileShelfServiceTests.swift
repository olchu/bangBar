import AppKit
import UniformTypeIdentifiers

@main
struct FileShelfServiceTests {
    @MainActor
    static func main() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("file-shelf-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storageURL = directory.appendingPathComponent("shelf.json")

        func makeFile(_ name: String) -> URL {
            let url = directory.appendingPathComponent(name)
            try? Data(name.utf8).write(to: url)
            return url
        }

        var shelf = FileShelfService(storageURL: storageURL)
        let report = makeFile("report.pdf")
        let photo = makeFile("photo.png")
        shelf.add([report, photo])
        expect(shelf.files.map(\.name) == ["report.pdf", "photo.png"], "files are added in drop order")

        shelf.add([report])
        expect(shelf.files.map(\.name) == ["report.pdf", "photo.png"], "a file already on the shelf is not added twice")
        shelf.add([photo])
        expect(shelf.files.map(\.name) == ["photo.png", "report.pdf"], "re-adding a file moves it to the front")

        shelf.add([URL(string: "https://example.com/file.pdf")!])
        expect(shelf.files.count == 2, "web URLs are ignored")
        print("PASS: adding")

        let renamed = directory.appendingPathComponent("report-final.pdf")
        try? FileManager.default.moveItem(at: report, to: renamed)
        prune(shelf)
        expect(shelf.files.map(\.name) == ["photo.png", "report-final.pdf"], "a renamed file is still found")
        expect(shelf.url(for: shelf.files[1])?.lastPathComponent == "report-final.pdf", "the renamed file resolves")

        try? FileManager.default.removeItem(at: photo)
        prune(shelf)
        expect(shelf.files.map(\.name) == ["report-final.pdf"], "a deleted file leaves the shelf")
        print("PASS: moved and deleted files")

        shelf.add((0..<FileShelfService.maximumFileCount).map { makeFile("file-\($0).txt") })
        expect(shelf.files.count == FileShelfService.maximumFileCount, "the shelf keeps at most the limit")
        expect(!shelf.files.contains { $0.name == "report-final.pdf" }, "the oldest file is dropped first")
        print("PASS: limit")

        Thread.sleep(forTimeInterval: 0.3)
        shelf = FileShelfService(storageURL: storageURL)
        expect(shelf.files.count == FileShelfService.maximumFileCount, "the shelf is restored after relaunch")
        shelf.clear()
        expect(shelf.files.isEmpty, "clear empties the shelf")
        expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("file-0.txt").path), "clear keeps the files")
        print("PASS: persistence and clear")

        let png = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!.representation(using: .png, properties: [:])!
        let userFile = makeFile("notes.txt")
        let imageProvider = NSItemProvider()
        imageProvider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            completion(png, nil)
            return nil
        }
        let providers = [
            NSItemProvider(object: userFile as NSURL),
            imageProvider,
            NSItemProvider(object: URL(string: "https://www.example.com/page")! as NSURL),
            NSItemProvider(object: "plain text" as NSString),
        ]
        var imported: [URL]?
        let accepted = FileShelfImporter.importFiles(from: providers, into: shelf.importsDirectory) { imported = $0 }
        expect(accepted, "a drop with files, images and links is accepted")
        let deadline = Date().addingTimeInterval(5)
        while imported == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let names = imported?.map(\.lastPathComponent) ?? []
        expect(names.count == 3, "text without a file or link is skipped, got \(names)")
        expect(names[0] == "notes.txt", "a dropped file is kept as it is")
        expect(names[1].hasPrefix("Dropped Image") && names[1].hasSuffix(".png"), "a dropped image becomes a PNG")
        expect(names[2].hasPrefix("example.com") && names[2].hasSuffix(".webloc"), "a dropped link becomes a web location")
        expect(!FileShelfImporter.importFiles(from: [NSItemProvider(object: "text" as NSString)], into: shelf.importsDirectory) { _ in },
               "a text-only drop is refused")
        print("PASS: importing")

        shelf.add(imported ?? [])
        let image = shelf.files.first { $0.name.hasSuffix(".png") }!
        let imageURL = shelf.url(for: image)!
        shelf.remove(image)
        expect(!FileManager.default.fileExists(atPath: imageURL.path), "removing an imported image deletes the shelf's copy")
        shelf.clear()
        expect(FileManager.default.fileExists(atPath: userFile.path), "clearing never deletes the user's files")
        expect((try? FileManager.default.contentsOfDirectory(atPath: shelf.importsDirectory.path))?.isEmpty ?? true,
               "clearing deletes the remaining imported copies")
        print("PASS: imported copies")

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("BangBarTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let detector = FileDragDetector(pasteboard: pasteboard)
        expect(!detector.update(isNearPanel: true), "a drag that wrote nothing new is not a file drag")
        detector.mouseUp()
        pasteboard.clearContents()
        pasteboard.writeObjects([userFile as NSURL])
        expect(!detector.update(isNearPanel: false), "a file drag far from the notch is not classified yet")
        expect(detector.update(isNearPanel: true), "a file drag at the notch is a file drag")
        expect(detector.update(isNearPanel: false), "it stays one after leaving the notch")
        detector.mouseUp()
        expect(!detector.update(isNearPanel: true), "the next drag starts unclassified")
        detector.mouseUp()
        pasteboard.clearContents()
        pasteboard.setString("selected text", forType: .string)
        expect(!detector.update(isNearPanel: true), "a text selection drag is not a file drag")
        detector.mouseUp()
        detector.ownMouseDown()
        pasteboard.clearContents()
        pasteboard.writeObjects([userFile as NSURL])
        detector.mouseMoved()
        expect(!detector.update(isNearPanel: true), "a card dragged out of the shelf does not make the next drag a file drag")
        print("PASS: drag detection")
    }

    @MainActor
    static func prune(_ shelf: FileShelfService) {
        var isFinished = false
        Task {
            await shelf.pruneMissingFiles()
            isFinished = true
        }
        while !isFinished { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    static func expect(_ condition: Bool, _ message: String) {
        guard !condition else { return }
        print("FAIL: \(message)")
        exit(1)
    }
}
