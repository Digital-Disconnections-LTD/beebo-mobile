import SwiftUI
import UniformTypeIdentifiers

struct TranscriptDocument: FileDocument {
    static let readableContentTypes = TranscriptFormat.allCases.map {
        UTType(filenameExtension: $0.fileExtension, conformingTo: .plainText) ?? .plainText
    }
    let data: Data
    let filename: String
    let contentType: UTType

    init(text: String, title: String, format: TranscriptFormat) {
        data = Data(text.utf8)
        let name = ExportName.stem(title, fallback: "Transcript")
        filename = name + "." + format.fileExtension
        contentType = UTType(filenameExtension: format.fileExtension, conformingTo: .plainText) ?? .plainText
    }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
        filename = configuration.file.preferredFilename ?? "Transcript.txt"
        contentType = configuration.contentType
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
