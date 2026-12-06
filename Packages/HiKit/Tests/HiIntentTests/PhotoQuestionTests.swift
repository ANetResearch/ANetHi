import Foundation
import Testing
@testable import HiIntent

/// Round 6, owner item 3: a photo without words is understood on the device and Hi asks what to do, with 2-3 answers.
@Suite struct PhotoQuestionTests {
    // MARK: when the question is asked

    @Test func aPhotoOrScreenshotWithoutWordsIsAskedAbout() {
        #expect(PhotoQuestion.asks(text: "", kinds: [.image]))
        #expect(PhotoQuestion.asks(text: "  \n", kinds: [.screenshot]))
        #expect(PhotoQuestion.asks(text: "", kinds: [.link, .image]))
        #expect(PhotoQuestion.asks(text: "", kinds: [.image, .image]))
    }

    @Test func wordsOrOtherMediaAreRoutedAsBefore() {
        #expect(!PhotoQuestion.asks(text: "what is this", kinds: [.image]))
        #expect(!PhotoQuestion.asks(text: "", kinds: [.video]))
        #expect(!PhotoQuestion.asks(text: "", kinds: [.file]))
        #expect(!PhotoQuestion.asks(text: "", kinds: [.link]))
        #expect(!PhotoQuestion.asks(text: "", kinds: []))
    }

    // MARK: suggestions from findings

    @Test func textSuggestsKeepTheTextAskAndRemind() {
        let f = PhotoFindings(signals: MediaSignals(ocr: "Dinner with Mia\nFriday 7:30 pm at Luca's", scene: [.other]), isScreenshot: true)
        #expect(PhotoQuestion.suggestions(for: f) == [.keepText, .ask, .remind])
        #expect(PhotoQuestion.seen([f]) == .text("Dinner with Mia"))
    }

    @Test func aQRLinkSuggestsOpeningIt() {
        let f = PhotoFindings(signals: MediaSignals(codes: ["https://example.com/menu?t=4"]), isScreenshot: false)
        #expect(f.link?.host == "example.com")
        #expect(PhotoQuestion.suggestions(for: f) == [.openLink, .keep, .ask])
        #expect(PhotoQuestion.seen([f]) == .link(host: "example.com"))
    }

    @Test func aLoneLinkInTheTextIsALink() {
        let f = PhotoFindings(signals: MediaSignals(ocr: "www.example.org/tickets"), isScreenshot: false)
        #expect(f.link?.absoluteString == "https://www.example.org/tickets")
        #expect(PhotoQuestion.suggestions(for: f).first == .openLink)
        #expect(PhotoQuestion.seen([f]) == .link(host: "example.org"))
        // A link inside a paragraph is text, not "a link".
        let para = PhotoFindings(signals: MediaSignals(ocr: "Read the notes at example.org today\nand reply by Friday"), isScreenshot: true)
        #expect(para.link == nil)
        #expect(PhotoQuestion.suggestions(for: para).first == .keepText)
    }

    @Test func onlyWebLinksAreOpened() {
        #expect(PhotoQuestion.webURL("tel:+15550142") == nil)
        #expect(PhotoQuestion.webURL("someapp://pay?x=1") == nil)
        #expect(PhotoQuestion.webURL("WIFI:S:home;T:WPA;P:secret;;") == nil)
        #expect(PhotoQuestion.webURL("http://localhost") == nil)
        #expect(PhotoQuestion.webURL("https://example.com") != nil)
        // A code that is not a link is text worth keeping.
        let f = PhotoFindings(signals: MediaSignals(codes: ["4006381333931"]), isScreenshot: false)
        #expect(f.link == nil && f.text == "4006381333931")
        #expect(PhotoQuestion.suggestions(for: f) == [.keepText, .ask, .remind])
    }

    @Test func aReceiptOrDocumentSuggestsKeepingItAsADocument() {
        let r = PhotoFindings(signals: MediaSignals(ocr: "Corner Cafe\nCoffee 3.50\nBagel 4.25\nTotal 7.75", scene: [.receipt]), isScreenshot: false)
        #expect(PhotoQuestion.suggestions(for: r) == [.keepDocument, .ask, .remind])
        #expect(PhotoQuestion.seen([r]) == .receipt)
        let d = PhotoFindings(signals: MediaSignals(ocr: "Lease agreement\nThe tenant agrees to pay", scene: [.other], document: true), isScreenshot: false)
        #expect(PhotoQuestion.suggestions(for: d).first == .keepDocument)
        #expect(PhotoQuestion.seen([d]) == .document)
    }

    @Test func aScreenshotIsNotADocumentButAReceiptScreenshotIsAReceipt() {
        let s = PhotoFindings(signals: MediaSignals(ocr: "Quarterly plan\n1. Ship\n2. Review", scene: [.document], document: true), isScreenshot: true)
        #expect(PhotoQuestion.suggestions(for: s).first == .keepText)
        let r = PhotoFindings(signals: MediaSignals(ocr: "Order 8832\nItem 12.00\nTotal 12.00", scene: [.receipt]), isScreenshot: true)
        #expect(PhotoQuestion.suggestions(for: r).first == .keepDocument)
    }

    @Test func aPhotoWithAWordOnItIsNotText() {
        // The brand on a bicycle frame, a single word on a mug.
        let f = PhotoFindings(signals: MediaSignals(ocr: "Retrospec", scene: [.product]), isScreenshot: false)
        #expect(!f.hasText)
        #expect(PhotoQuestion.suggestions(for: f) == [.keep, .ask])
        #expect(PhotoQuestion.seen([f]) == .scene(.product))
        // A document outline with nothing readable on it is not a document.
        let blank = PhotoFindings(signals: MediaSignals(document: true), isScreenshot: false)
        #expect(!blank.isDocument)
    }

    @Test func nothingFoundSuggestsKeepAndAsk() {
        let f = PhotoFindings(signals: .empty, isScreenshot: false)
        #expect(PhotoQuestion.suggestions(for: f) == [.keep, .ask])
        #expect(PhotoQuestion.seen([f]) == nil)
        #expect(PhotoQuestion.suggestions(for: []) == [.keep, .ask])
    }

    @Test func facesAreOnlyACount() {
        let f = PhotoFindings(signals: MediaSignals(scene: [.person, .place], faces: 3), isScreenshot: false)
        #expect(PhotoQuestion.suggestions(for: f) == [.keep, .ask])
        #expect(PhotoQuestion.seen([f]) == .people(3))
    }

    @Test func everySetHasOneWayToKeepAndAtMostThree() {
        let all: [PhotoFindings] = [
            PhotoFindings(), PhotoFindings(text: "Call Anna at five", isScreenshot: true), PhotoFindings(link: URL(string: "https://a.example")),
            PhotoFindings(text: "Total 3.00\nTea 3.00", scenes: [.receipt]), PhotoFindings(scenes: [.food]),
        ]
        for f in all {
            let s = PhotoQuestion.suggestions(for: f)
            #expect((2...3).contains(s.count))
            #expect(s.filter { [.keep, .keepText, .keepDocument].contains($0) }.count == 1)
            #expect(s.contains(.ask))
        }
    }

    @Test func severalPhotosFollowTheOneWithMostToSay() {
        let plain = PhotoFindings(scenes: [.food])
        let link = PhotoFindings(link: URL(string: "https://example.com"))
        #expect(PhotoQuestion.suggestions(for: [plain, link]).first == .openLink)
        #expect(PhotoQuestion.link([plain, link])?.host == "example.com")
        let a = PhotoFindings(text: "first line", isScreenshot: true), b = PhotoFindings(text: "second line\nfirst line", isScreenshot: true)
        #expect(PhotoQuestion.keptText([a, b]) == "first line\nsecond line")
    }

    @Test func theSeenLineSkipsTheStatusBarTime() {
        let f = PhotoFindings(signals: MediaSignals(ocr: "9:41\nDinner with Mia\nFriday 7:30 pm"), isScreenshot: true)
        #expect(PhotoQuestion.seen([f]) == .text("Dinner with Mia"))
    }

    @Test func longFirstLinesAreShortened() {
        let f = PhotoFindings(text: "This is a very long first line of a screenshot that goes on", isScreenshot: true)
        guard case .text(let t) = PhotoQuestion.seen([f]) else { Issue.record("no text"); return }
        #expect(t.count <= 28 && t.hasSuffix("…"))
    }

    // MARK: the media context carries the codes (a question typed about a QR code knows its link)

    @MainActor @Test func mediaContextIncludesBarcodePayloads() {
        let sig = MediaSignals(ocr: "", scene: [], codes: ["https://example.com/m"])
        let i = SendInput(context: ContextInput(attachments: [AttachmentSignal(kind: .image, signals: sig)], text: "what is this"))
        #expect(IntentRouter.mediaContext(i)?.contains("code: https://example.com/m") == true)
    }
}
