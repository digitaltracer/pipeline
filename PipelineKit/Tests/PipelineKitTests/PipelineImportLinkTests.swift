import Foundation
import Testing
@testable import PipelineKit

private let sample = #"{"pipelineImport": 1, "source": {"kind": "web", "ref": "https://example.com/jobs/1"}, "items": [{"type": "application", "company": "Acme", "role": "iOS Engineer ~ Café?"}]}"#

private func link(_ encoded: String) -> URL {
    URL(string: "pipeline://import?d=\(encoded)")!
}

@Test func importLinkRoundTripsJSON() throws {
    let url = try #require(PipelineImportLink.url(for: sample))

    #expect(url.absoluteString.hasPrefix("pipeline://import?d="))
    #expect(PipelineImportLink.isImportLink(url))
    #expect(try PipelineImportLink.json(from: url) == sample)
    #expect(try PipelineImportDecoder.decode(text: PipelineImportLink.json(from: url)).items.count == 1)
}

@Test func importLinkReadsBase64URLWithOrWithoutPaddingAndPlainBase64() throws {
    // Plain base64 of these bytes is "+/+/AQ==".
    let bytes = Data([0xFB, 0xFF, 0xBF, 0x01])
    let plain = bytes.base64EncodedString()
    let url = PipelineImportLink.encodeBase64URL(bytes)

    #expect(plain == "+/+/AQ==")
    #expect(url == "-_-_AQ")
    #expect(PipelineImportLink.decodeBase64URL(url) == bytes)
    #expect(PipelineImportLink.decodeBase64URL(plain) == bytes)
    #expect(PipelineImportLink.decodeBase64URL(url + "==") == bytes)
}

@Test func importLinkRefusesMissingDamagedOrNonTextData() {
    #expect(throws: PipelineImportLinkError.missingData) { try PipelineImportLink.json(from: URL(string: "pipeline://import")!) }
    #expect(throws: PipelineImportLinkError.missingData) { try PipelineImportLink.json(from: link("")) }
    #expect(throws: PipelineImportLinkError.notBase64) { try PipelineImportLink.json(from: link("abcde")) }
    #expect(throws: PipelineImportLinkError.notBase64) { try PipelineImportLink.json(from: link("ab*d")) }
    let invalidUTF8 = PipelineImportLink.encodeBase64URL(Data([0xFF, 0xFE, 0xFD]))
    #expect(throws: PipelineImportLinkError.notText) { try PipelineImportLink.json(from: link(invalidUTF8)) }
}

@Test func importLinkRefusesImportsOverTheSizeLimit() {
    let limit = PipelineImportLink.maxJSONBytes
    let atLimit = String(repeating: "a", count: limit)
    let overLimit = String(repeating: "a", count: limit + 1)

    #expect(PipelineImportLink.url(for: overLimit) == nil)
    let fits = PipelineImportLink.url(for: atLimit)
    #expect(fits != nil)
    if let fits { #expect((try? PipelineImportLink.json(from: fits)) == atLimit) }

    let encodedOver = PipelineImportLink.encodeBase64URL(Data(overLimit.utf8))
    #expect(throws: PipelineImportLinkError.tooLarge(limit: limit)) { try PipelineImportLink.json(from: link(encodedOver)) }
    let huge = String(repeating: "A", count: PipelineImportLink.maxEncodedLength + 4)
    #expect(throws: PipelineImportLinkError.tooLarge(limit: limit)) { try PipelineImportLink.json(from: link(huge)) }
}

@Test func importLinkTellsTheTwoLinksApart() {
    #expect(PipelineImportLink.isReviewLink(URL(string: PendingPipelineImportService.reviewURLString)!))
    #expect(PipelineImportLink.isReviewLink(URL(string: "PIPELINE://imports/review")!))
    #expect(!PipelineImportLink.isReviewLink(URL(string: "pipeline://imports")!))
    #expect(!PipelineImportLink.isReviewLink(URL(string: "pipeline://job-imports")!))
    #expect(!PipelineImportLink.isImportLink(URL(string: "pipeline://imports/review")!))
    #expect(!PipelineImportLink.isImportLink(URL(string: "https://import?d=abc")!))
}
