// Print every text a picture shows, with its box in percent of the picture, measured from the top left.
//   swiftc -O label-boxes.swift -o label-boxes && ./label-boxes PICTURE...
//   or: swift label-boxes.swift PICTURE...
// Output: a JSON object, file path to a list of {"text", "x", "y", "w", "h", "confidence"}.
// Add --languages ru-RU,en-US to name the order of the languages; the first one weighs the most.
import Foundation
import ImageIO
import Vision

struct Label: Codable {
    let text: String
    let x: Double, y: Double, w: Double, h: Double
    let confidence: Double
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func percent(_ value: CGFloat) -> Double { (Double(value) * 10_000).rounded() / 100 }

func labels(in path: String, languages: [String]) -> [Label] {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("Not a picture: " + path) }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = languages
    request.usesLanguageCorrection = true
    // Small captions on a full-window picture are far below the default share of its height.
    request.minimumTextHeight = 0
    do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
    catch { fail("Recognition failed for \(path): \(error.localizedDescription)") }
    return (request.results ?? []).compactMap { observation in
        guard let text = observation.topCandidates(1).first else { return nil }
        // Vision measures from the bottom left.
        let box = observation.boundingBox
        return Label(text: text.string, x: percent(box.minX), y: percent(1 - box.maxY),
                     w: percent(box.width), h: percent(box.height),
                     confidence: (Double(text.confidence) * 100).rounded() / 100)
    }.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
}

var paths = Array(CommandLine.arguments.dropFirst())
var languages = ["en-US", "ro-RO", "ru-RU"]
if let flag = paths.firstIndex(of: "--languages") {
    guard flag + 1 < paths.count else { fail("--languages needs a list") }
    languages = paths[flag + 1].split(separator: ",").map(String.init)
    paths.removeSubrange(flag...(flag + 1))
}
guard !paths.isEmpty else { fail("Usage: label-boxes [--languages en-US,ro-RO,ru-RU] PICTURE...") }
var result: [String: [Label]] = [:]
for path in paths { result[path] = labels(in: path, languages: languages) }
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
FileHandle.standardOutput.write(try encoder.encode(result) + Data("\n".utf8))
