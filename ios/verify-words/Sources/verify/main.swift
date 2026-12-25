import Foundation

setvbuf(stdout, nil, _IONBF, 0)

struct PhoneLyrics {
    struct Word: Equatable { let text: String; let start: Double }
    struct Line: Equatable { let text: String; let start: Double?; var words: [Word]? = nil }
}

// usage: verify (audio "line")...
var at = 1
let arguments = CommandLine.arguments
while at + 1 < arguments.count {
    let file = URL(fileURLWithPath: arguments[at])
    let text = arguments[at + 1]
    at += 2
    let result = await WordAligner.shared.align(lines: [PhoneLyrics.Line(text: text, start: 0)], file: file,
                                                expectedLength: nil)
    let words = result?.first ?? nil
    print("WADBG RESULT \(file.lastPathComponent) '\(text)' ran=\(result != nil) words=\(words?.map { "\($0.text)@\($0.start)" } ?? [])")
}
