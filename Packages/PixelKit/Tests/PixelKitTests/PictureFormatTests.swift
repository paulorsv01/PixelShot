import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import PixelKit

struct PictureFormatTests {
    private static let picture: CGImage = {
        let canvas = Canvas(width: 120, height: 80)
        canvas.fill(PixelRect(x: 20, y: 20, width: 40, height: 40), .blue)
        return canvas.image
    }()

    @Test(arguments: PictureFormat.allCases) func everyFormatKeepsTheSizeAndTheScale(_ format: PictureFormat) throws {
        let data = try FinishedPicture.image(Self.picture).file(scale: 2, PictureOptions(format: format))
        let image = try #require(ImageFile.decode(data))
        #expect(image.width == 120 && image.height == 80)
        #expect(ImageFile.scale(of: data) == 2)
        #expect(PictureFormat(pathExtension: format.fileExtension.uppercased()) == format)
    }

    @Test func aReducedPictureHasOnePixelForEachPoint() throws {
        let data = try FinishedPicture.image(Self.picture).file(scale: 2, PictureOptions(isReduced: true))
        let image = try #require(ImageFile.decode(data))
        #expect(image.width == 60 && image.height == 40)
        #expect(ImageFile.scale(of: data) == 1)
        // There is nothing to reduce on a display without Retina.
        #expect(try ImageFile.decode(FinishedPicture.image(Self.picture).file(scale: 1, PictureOptions(isReduced: true)))?.width == 120)
    }

    @Test func theFileOfTheHistoryIsPassedOnAsItIs() throws {
        let stored = try ImageFile.png(Self.picture, scale: 2)
        #expect(try FinishedPicture.png(stored).file(scale: 2) == stored)
    }

    @Test func aPhotoFromAPhoneIsTheRightWayUp() throws {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        // Turned to the left, so its top is on the left side of the pixels.
        CGImageDestinationAddImage(destination, Self.picture, [kCGImagePropertyOrientation: 6] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let image = try #require(ImageFile.decode(data as Data))
        #expect(image.width == 80 && image.height == 120)
        let pixels = try #require(PixelBuffer(image))
        #expect(pixels.color(40, 40)[0] < 60)
        #expect(pixels.color(10, 100)[0] > 240)
    }

    @Test func transparentCornersBecomeWhiteInAJPEG() throws {
        let context = try #require(CGContext(
            data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let image = try #require(context.makeImage())
        let data = try FinishedPicture.image(image).file(scale: 1, PictureOptions(format: .jpeg))
        #expect(try #require(ImageFile.decode(data).flatMap { PixelBuffer($0) }).color(4, 4)[0] > 250)
    }
}

struct FileNamePatternTests {
    private static func record(app: String? = "Safari", window: String? = "Preços: 10/20", name: String? = nil) -> ShotRecord {
        ShotRecord(
            createdAt: Date(timeIntervalSince1970: 1_798_000_500), kind: .window, appName: app, windowTitle: window, name: name,
            pixelWidth: 1280, pixelHeight: 800, scale: 2
        )
    }

    private static func name(_ pattern: String, _ record: ShotRecord = record()) -> String {
        FileNamePattern(pattern).name(of: record, in: .gmt)
    }

    @Test func fillsInWhatIsKnown() {
        #expect(Self.name(FileNamePattern.standard.text) == "PixelShot 2026-12-23 04.35.00")
        #expect(Self.name("{App} {width}x{height}") == "Safari 1280x800")
    }

    @Test func whatFinderRefusesIsReplaced() { #expect(Self.name("{window}") == "Preços- 10-20") }

    @Test func somethingUnknownLeavesNoHole() {
        #expect(Self.name("{app} - {window} {width}", Self.record(app: nil, window: nil)) == "1280")
        #expect(Self.name("{app}", Self.record(app: nil)) == "PixelShot 2026-12-23 04.35.00")
        #expect(Self.name("  ") == "PixelShot 2026-12-23 04.35.00")
    }

    @Test func aNamedCaptureKeepsItsName() { #expect(Self.name("{app}", Self.record(name: "Checkout")) == "Checkout") }

    @Test func aLongTitleStillFitsTheDisk() {
        #expect(Self.name("{window}", Self.record(window: String(repeating: "é", count: 400))).utf8.count <= 200)
    }
}
