import Foundation
import Testing
@testable import STCore

@Suite("Covers")
struct CoverTests {
    private let width = 40
    private let height = 60

    /// A blue figure from `top` down on a white page, and its cutout.
    private func drawing(top: Int = 12, figure: CoverColor = CoverColor(red: 0.1, green: 0.3, blue: 0.9), page: CoverColor = .white) -> (pixels: [UInt8], mask: [UInt8]) {
        var pixels: [UInt8] = []
        var mask: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                let inside = y >= top && (10..<30).contains(x)
                let color = inside ? figure : page
                pixels += [color.red, color.green, color.blue].map { UInt8(($0 * 255).rounded()) } + [255]
                mask.append(inside ? 255 : 0)
            }
        }
        return (pixels, mask)
    }

    // MARK: Colors

    @Test func hexRoundTripsAndRejectsAnythingElse() {
        #expect(CoverColor(hex: "#1f45e0")?.hex == "#1f45e0")
        #expect(CoverColor(hex: "0a0b0c")?.hex == "#0a0b0c")
        #expect(CoverColor(hex: "#fff") == nil)
        #expect(CoverColor(hex: "#zzzzzz") == nil)
    }

    @Test func hueSurvivesTheConversionBothWays() {
        for hue in stride(from: 0.0, to: 1.0, by: 0.07) {
            let (back, saturation, value) = CoverColor(hue: hue, saturation: 0.7, value: 0.8).hsv
            #expect(abs(back - hue) < 0.001 && abs(saturation - 0.7) < 0.001 && abs(value - 0.8) < 0.001, "\(hue)")
        }
    }

    @Test func bubblesGetDarkEnoughForWhiteText() {
        for hue in stride(from: 0.0, to: 1.0, by: 0.1) {
            #expect(CoverColor(hue: hue, saturation: 0.8, value: 1).underWhiteText.contrast(with: .white) >= 4.5)
        }
        let dark = CoverColor(red: 0.1, green: 0.1, blue: 0.3)
        #expect(dark.underWhiteText == dark)
    }

    // MARK: Trust and cutout

    @Test func aCleanCutoutTakesItsColorFromTheFigure() {
        let (pixels, mask) = drawing()
        let cover = CoverAnalysis(pixels: pixels, mask: mask, width: width, height: height)
        #expect(cover.trust == .sure)
        #expect(abs(cover.field.hsv.hue - 0.625) < 0.04)
        #expect(cover.field.contrast(with: cover.ink) >= 3)
        #expect(cover.headroom == Double(12) / Double(height))
        #expect(cover.mask == mask)
    }

    @Test func doubtfulCutoutsHideOverTheDrawingsOwnBackground() {
        let page = CoverColor(red: 0.05, green: 0.05, blue: 0.08)
        let (pixels, clean) = drawing(page: page)
        // 45 % of the picture is neither in nor out.
        let mask = clean.enumerated().map { $0.offset % 20 < 9 ? UInt8(120) : $0.element }
        let cover = CoverAnalysis(pixels: pixels, mask: mask, width: width, height: height)
        #expect(cover.trust == .unsure)
        #expect(cover.mask == mask)
        #expect(abs(cover.field.red - page.red) < 0.01 && abs(cover.field.blue - page.blue) < 0.01)
        #expect(cover.ink.contrast(with: cover.field) >= 4.8)
    }

    /// A mauve background left pale letters at 2.8, hard to read.
    @Test func lettersReadOverMiddlingBackgrounds() {
        for page in ["#a779a4", "#808080", "#4a4f57", "#8f8f6a"].compactMap(CoverColor.init(hex:)) {
            let (pixels, _) = drawing(page: page)
            let cover = CoverAnalysis(pixels: pixels, mask: nil, width: width, height: height)
            #expect(cover.ink.contrast(with: cover.field) >= 4.4, "\(page.hex) \(cover.ink.hex)")
        }
    }

    @Test func failedAndMissingCutoutsKeepTheWholePicture() {
        let (pixels, clean) = drawing()
        let whole = [UInt8](repeating: 255, count: clean.count)
        let masks: [[UInt8]?] = [nil, clean.map { _ in 128 }, clean.map { _ in 0 }, whole]
        for mask in masks {
            let cover = CoverAnalysis(pixels: pixels, mask: mask, width: width, height: height)
            #expect(cover.trust == .failed)
            #expect(cover.mask == whole)
            #expect(cover.field.luminance > 0.9)
            #expect(cover.ink.contrast(with: cover.field) >= 4.5)
        }
    }

    @Test func onlyTheBiggestFigureStays() {
        var (_, mask) = drawing()
        for y in 40..<50 { mask[y * width + 2] = 255 }
        let kept = CoverAnalysis.largestFigure(in: mask, width: width, height: height)
        #expect(kept[45 * width + 2] == 0)
        #expect(kept[45 * width + 20] == 255)
    }

    @Test func emptyPicturesDoNotCrash() {
        #expect(CoverAnalysis(pixels: [], mask: nil, width: 0, height: 0).trust == .failed)
        #expect(CoverAnalysis(pixels: [1, 2], mask: [3], width: 4, height: 4).trust == .failed)
    }

    // MARK: Text

    @Test func longNamesKeepTheirFirstWord() {
        #expect(CoverName.display("New Jersey") == "NEW JERSEY")
        #expect(CoverName.display("Mai Sakurajima") == "MAI")
        #expect(CoverName.display("Jeanne d'Arc Alter") == "JEANNE")
        #expect(CoverName.display("  El   Barto de Springfield ") == "EL BARTO DE SPRINGFIELD")
        #expect(CoverName.display("Supercalifragilistica") == "SUPERCALIFRAGILISTICA")
    }

    @Test func previewsShowWhatIsSaid() {
        #expect(SpokenPreview.text(from: "*estiro los brazos*\n\n¡Qué mandón! Me gusta.") == "¡Qué mandón! Me gusta.")
        #expect(SpokenPreview.text(from: "Hola *te miro* otra vez") == "Hola otra vez")
        #expect(SpokenPreview.text(from: "*solo sonrío*") == "solo sonrío")
        #expect(SpokenPreview.text(from: "2 * 3 son seis") == "2 3 son seis")
        #expect(SpokenPreview.text(from: "**¡No!** Ven.") == "¡No! Ven.")
    }

    // MARK: Chat look

    @Test func narrowerLooksWinAndNewChoicesShowAtOnce() {
        var metadata = JSONObject()
        var settings: JSONObject = ["power_user": ["keep": 1]]
        func look(_ owner: String = "NJ.png") -> ChatLook { ChatLook(metadata: metadata, owner: owner, settings: settings) }
        func apply(_ change: ChatLook.Change, _ scope: ChatLook.Scope) {
            ChatLook.apply(change, at: scope, owner: "NJ.png", metadata: &metadata, settings: &settings)
        }
        #expect(look().backdrop == nil)
        #expect(look().bubble == .solid)

        apply(.backdrop(.color), .everywhere)
        apply(.backdrop(.art), .character)
        #expect(look().backdrop == .art)
        #expect(look("Mai.png").backdrop == .color)
        apply(.backdrop(.none), .chat)
        #expect(look().backdrop == ChatLook.Backdrop.none)

        apply(.bubble(.glass), .chat)
        apply(.bubble(.bare), .everywhere)
        #expect(look().bubble == .bare)
        apply(.dim(3), .character)
        #expect(look().dim == 0.9)
        #expect(look("Mai.png").dim == nil)
        // The shared shade and blur are the ones Appearance shows.
        apply(.dim(0.3), .everywhere)
        apply(.blur(12), .everywhere)
        #expect(look().dim == nil)
        #expect(settings["power_user"]?["ios_background_dim"] == 0.3)
        #expect(settings["power_user"]?["blur_strength"] == 12)
        #expect(settings["power_user"]?["keep"] == 1)
    }

    @Test func picturesGoToSillyTavernsOwnKeys() {
        var metadata = JSONObject()
        var settings = JSONObject()
        func apply(_ change: ChatLook.Backdrop, _ scope: ChatLook.Scope) {
            ChatLook.apply(.backdrop(change), at: scope, owner: "NJ.png", metadata: &metadata, settings: &settings)
        }
        func shown() -> ChatLook.Backdrop? { ChatLook(metadata: metadata, owner: "NJ.png", settings: settings).backdrop }

        apply(.file("beach day.png"), .chat)
        #expect(metadata["custom_background"]?.stringValue == BackgroundSettings.cssURL(for: "beach day.png"))
        #expect(shown() == .file("beach day.png"))
        apply(.file("royal.jpg"), .everywhere)
        #expect(metadata["custom_background"] == nil)
        #expect(BackgroundSettings(settings: settings).globalBackground == "royal.jpg")
        #expect(shown() == .file("royal.jpg"))
        apply(.color, .everywhere)
        #expect(BackgroundSettings(settings: settings).globalBackground == nil)
        #expect(shown() == .color)
        apply(.art, .everywhere)
        #expect(settings["power_user"]?["waifuMode"] == true)
        #expect(shown() == .art)
        apply(.none, .everywhere)
        #expect(settings["power_user"]?["waifuMode"] == false)
        #expect(shown() == nil)
    }

    @Test func portraitModeStillShowsTheArt() {
        let settings: JSONObject = ["power_user": ["waifuMode": true]]
        #expect(ChatLook(metadata: JSONObject(), owner: "NJ.png", settings: settings).backdrop == .art)
    }

    @Test func coverEditsRoundTripAndCleanUp() {
        var edit = CoverEdit()
        edit.field = CoverColor(hex: "#cf2a20")
        edit.usesCutout = false
        edit.zoom = 1.4
        edit.offsetY = -0.2
        var powerUser: JSONObject = ["other": true]
        edit.store(in: &powerUser, avatar: "NJ.png")
        #expect(CoverEdit(settings: ["power_user": .object(powerUser)], avatar: "NJ.png") == edit)
        #expect(CoverEdit(settings: ["power_user": .object(powerUser)], avatar: "Mai.png") == CoverEdit())
        CoverEdit().store(in: &powerUser, avatar: "NJ.png")
        #expect(powerUser == ["other": true])
    }
}
