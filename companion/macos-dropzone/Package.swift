// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SessionNoteDropZone",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "SessionNoteDropZone", path: "Sources"),
        .testTarget(name: "NoteStoreTests", dependencies: ["SessionNoteDropZone"], path: "Tests")
    ]
)
