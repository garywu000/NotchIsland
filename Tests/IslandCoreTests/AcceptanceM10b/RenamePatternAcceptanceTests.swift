import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance M10b: RenamePattern")
struct RenamePatternAcceptanceTests {
    private static func makeGregorianCalendar(secondsFromGMT: Int = 0) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: secondsFromGMT)!
        return calendar
    }

    private static func makeUTCDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int
    ) -> Date {
        let calendar = makeGregorianCalendar(secondsFromGMT: 0)
        let components = DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        return calendar.date(from: components)!
    }

    // MARK: - Presets

    @Test func presetsMatchContractAndApplyCleanly() {
        #expect(RenamePattern.presets == ["{date} {name}", "{name} {n:2}", "{parent} – {name}"])

        let calendar = Self.makeGregorianCalendar()
        let date = Self.makeUTCDate(year: 2026, month: 3, day: 7, hour: 9, minute: 5, second: 4)

        let datePreset = RenamePattern.apply(
            RenamePattern.presets[0],
            name: "receipt.pdf",
            isFolder: false,
            date: date,
            index: 1,
            parent: "Expenses",
            calendar: calendar
        )
        #expect(datePreset == "2026-03-07 receipt.pdf")

        let numberedPreset = RenamePattern.apply(
            RenamePattern.presets[1],
            name: "receipt.pdf",
            isFolder: false,
            date: date,
            index: 4,
            parent: "Expenses",
            calendar: calendar
        )
        #expect(numberedPreset == "receipt 04.pdf")

        let parentPreset = RenamePattern.apply(
            RenamePattern.presets[2],
            name: "receipt.pdf",
            isFolder: false,
            date: date,
            index: 1,
            parent: "Expenses",
            calendar: calendar
        )
        #expect(parentPreset == "Expenses – receipt.pdf")
    }

    // MARK: - All Tokens & Literal Text

    @Test func applyReplacesAllTokensWithFixedUTCGregorianDate() {
        let calendar = Self.makeGregorianCalendar()
        let morningDate = Self.makeUTCDate(year: 2026, month: 3, day: 7, hour: 9, minute: 5, second: 4)
        let afternoonDate = Self.makeUTCDate(year: 2026, month: 11, day: 27, hour: 16, minute: 42, second: 59)

        let allTokens = RenamePattern.apply(
            "{date}_{time}_{parent}_{name}_{n}_{n:3}.{ext}",
            name: "invoice.pdf",
            isFolder: false,
            date: morningDate,
            index: 7,
            parent: "Taxes",
            calendar: calendar
        )
        #expect(allTokens == "2026-03-07_090504_Taxes_invoice_7_007.pdf")

        let twentyFourHour = RenamePattern.apply(
            "{date}-{time}-{name}",
            name: "log.txt",
            isFolder: false,
            date: afternoonDate,
            index: 1,
            parent: "",
            calendar: calendar
        )
        #expect(twentyFourHour == "2026-11-27-164259-log.txt")

        let midnightDate = Self.makeUTCDate(year: 2026, month: 1, day: 1, hour: 0, minute: 0, second: 0)
        let midnightResult = RenamePattern.apply(
            "{date}_{time}_{name}",
            name: "start.txt",
            isFolder: false,
            date: midnightDate,
            index: 1,
            parent: "",
            calendar: calendar
        )
        #expect(midnightResult == "2026-01-01_000000-start.txt" || midnightResult == "2026-01-01_000000_start.txt")
        #expect(midnightResult == "2026-01-01_000000_start.txt")

        let literalAndUnicode = RenamePattern.apply(
            "Final – {name} (v{n}) 🌅",
            name: "deck.key",
            isFolder: false,
            date: morningDate,
            index: 2,
            parent: "Work",
            calendar: calendar
        )
        #expect(literalAndUnicode == "Final – deck (v2) 🌅.key")

        let repeatedTokens = RenamePattern.apply(
            "{name}-{name}-{n}-{n:2}",
            name: "clip.mp4",
            isFolder: false,
            date: morningDate,
            index: 3,
            parent: "",
            calendar: calendar
        )
        #expect(repeatedTokens == "clip-clip-3-03.mp4")

        let unknownBraces = RenamePattern.apply(
            "{unknown}_{name}",
            name: "notes.md",
            isFolder: false,
            date: morningDate,
            index: 1,
            parent: "",
            calendar: calendar
        )
        #expect(unknownBraces == "{unknown}_notes.md")

        let defaultCalendarCall = RenamePattern.apply(
            "{name}_{n:2}",
            name: "photo.jpg",
            isFolder: false,
            date: morningDate,
            index: 5,
            parent: ""
        )
        #expect(defaultCalendarCall == "photo_05.jpg")
    }

    @Test func applyRespectsProvidedCalendarTimeZone() {
        let utcCalendar = Self.makeGregorianCalendar(secondsFromGMT: 0)
        let estCalendar = Self.makeGregorianCalendar(secondsFromGMT: -5 * 3600)
        let date = Self.makeUTCDate(year: 2026, month: 3, day: 7, hour: 2, minute: 30, second: 15)

        let utcResult = RenamePattern.apply(
            "{date}_{time}_{name}",
            name: "snap.png",
            isFolder: false,
            date: date,
            index: 1,
            parent: "",
            calendar: utcCalendar
        )
        let estResult = RenamePattern.apply(
            "{date}_{time}_{name}",
            name: "snap.png",
            isFolder: false,
            date: date,
            index: 1,
            parent: "",
            calendar: estCalendar
        )

        #expect(utcResult == "2026-03-07_023015_snap.png")
        #expect(estResult == "2026-03-06_213015_snap.png")
    }

    // MARK: - Counter & Zero-Padding Boundaries

    @Test func applyCounterAndZeroPaddingBoundaries() {
        let calendar = Self.makeGregorianCalendar()
        let date = Self.makeUTCDate(year: 2026, month: 6, day: 15, hour: 12, minute: 0, second: 0)

        let unpadded1 = RenamePattern.apply("shot-{n}", name: "a.jpg", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        let unpadded12 = RenamePattern.apply("shot-{n}", name: "a.jpg", isFolder: false, date: date, index: 12, parent: "", calendar: calendar)
        #expect(unpadded1 == "shot-1.jpg")
        #expect(unpadded12 == "shot-12.jpg")

        let pad1 = RenamePattern.apply("shot-{n:1}", name: "a.jpg", isFolder: false, date: date, index: 7, parent: "", calendar: calendar)
        #expect(pad1 == "shot-7.jpg")

        let pad2Single = RenamePattern.apply("shot-{n:2}", name: "a.jpg", isFolder: false, date: date, index: 9, parent: "", calendar: calendar)
        let pad2Exact = RenamePattern.apply("shot-{n:2}", name: "a.jpg", isFolder: false, date: date, index: 10, parent: "", calendar: calendar)
        let pad2Overflow = RenamePattern.apply("shot-{n:2}", name: "a.jpg", isFolder: false, date: date, index: 105, parent: "", calendar: calendar)
        #expect(pad2Single == "shot-09.jpg")
        #expect(pad2Exact == "shot-10.jpg")
        #expect(pad2Overflow == "shot-105.jpg")

        let pad3Single = RenamePattern.apply("shot-{n:3}", name: "a.jpg", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        let pad3Double = RenamePattern.apply("shot-{n:3}", name: "a.jpg", isFolder: false, date: date, index: 42, parent: "", calendar: calendar)
        let pad3Overflow = RenamePattern.apply("shot-{n:3}", name: "a.jpg", isFolder: false, date: date, index: 1234, parent: "", calendar: calendar)
        #expect(pad3Single == "shot-001.jpg")
        #expect(pad3Double == "shot-042.jpg")
        #expect(pad3Overflow == "shot-1234.jpg")

        let pad4 = RenamePattern.apply("shot-{n:4}", name: "a.jpg", isFolder: false, date: date, index: 7, parent: "", calendar: calendar)
        #expect(pad4 == "shot-0007.jpg")
    }

    // MARK: - Extensions, Multi-Dot Files, and Folders

    @Test func applyExtensionHandlingForFilesMultiDotAndFolders() {
        let calendar = Self.makeGregorianCalendar()
        let date = Self.makeUTCDate(year: 2026, month: 3, day: 7, hour: 9, minute: 5, second: 4)

        let implicitExt = RenamePattern.apply("{name}_copy", name: "photo.jpg", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(implicitExt == "photo_copy.jpg")

        let explicitExtAtEnd = RenamePattern.apply("{name}_copy.{ext}", name: "photo.jpg", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(explicitExtAtEnd == "photo_copy.jpg")

        let explicitExtInMiddle = RenamePattern.apply("{ext}_{name}", name: "photo.jpg", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(explicitExtInMiddle == "jpg_photo")

        let multiDotImplicit = RenamePattern.apply("{name}_v2", name: "backup.tar.gz", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(multiDotImplicit == "backup.tar_v2.gz")

        let multiDotExplicit = RenamePattern.apply("{name}-{ext}", name: "backup.tar.gz", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(multiDotExplicit == "backup.tar-gz")

        let extensionless = RenamePattern.apply("doc_{name}", name: "README", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(extensionless == "doc_README")
        #expect(!extensionless.hasSuffix("."))

        let dotfile = RenamePattern.apply("{name}_bak", name: ".gitignore", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(dotfile == ".gitignore_bak")

        let plainFolder = RenamePattern.apply("{date} {name}", name: "Photos", isFolder: true, date: date, index: 1, parent: "", calendar: calendar)
        #expect(plainFolder == "2026-03-07 Photos")

        let dottedFolder = RenamePattern.apply("{name}_backup", name: "Project.v2", isFolder: true, date: date, index: 1, parent: "", calendar: calendar)
        #expect(dottedFolder == "Project.v2_backup")
    }

    // MARK: - Illegal Character Sanitization & Whitespace Trimming

    @Test func applySanitizesSlashesAndColonsAndTrimsSpaces() {
        let calendar = Self.makeGregorianCalendar()
        let date = Self.makeUTCDate(year: 2026, month: 3, day: 7, hour: 9, minute: 5, second: 4)

        let literalSlashAndColon = RenamePattern.apply(
            "2026/03/07 09:05 {name}",
            name: "report.pdf",
            isFolder: false,
            date: date,
            index: 1,
            parent: "",
            calendar: calendar
        )
        #expect(literalSlashAndColon == "2026-03-07 09-05 report.pdf")

        let parentSlashAndColon = RenamePattern.apply(
            "{parent} {name}",
            name: "budget.xlsx",
            isFolder: false,
            date: date,
            index: 1,
            parent: "FY26/Q1:Draft",
            calendar: calendar
        )
        #expect(parentSlashAndColon == "FY26-Q1-Draft budget.xlsx")

        let leadingAndTrailingSpaces = RenamePattern.apply(
            "   {name}   ",
            name: "memo.txt",
            isFolder: false,
            date: date,
            index: 1,
            parent: "",
            calendar: calendar
        )
        #expect(leadingAndTrailingSpaces == "memo.txt")

        let emptyParentLeadingSpace = RenamePattern.apply(
            "{parent} {name}",
            name: "memo.txt",
            isFolder: false,
            date: date,
            index: 1,
            parent: "",
            calendar: calendar
        )
        #expect(emptyParentLeadingSpace == "memo.txt")

        let emptyParentTrailingSpace = RenamePattern.apply(
            "{name} {parent}",
            name: "memo.txt",
            isFolder: false,
            date: date,
            index: 1,
            parent: "",
            calendar: calendar
        )
        #expect(emptyParentTrailingSpace == "memo.txt")

        let explicitExtTrimmed = RenamePattern.apply(
            "  {name}.{ext}  ",
            name: "memo.txt",
            isFolder: false,
            date: date,
            index: 1,
            parent: "",
            calendar: calendar
        )
        #expect(explicitExtTrimmed == "memo.txt")

        let slashesOnlyRemainNonEmpty = RenamePattern.apply(
            "//::",
            name: "memo.txt",
            isFolder: false,
            date: date,
            index: 1,
            parent: "",
            calendar: calendar
        )
        #expect(slashesOnlyRemainNonEmpty == "----.txt")
    }

    // MARK: - Empty Result Fallback

    @Test func applyEmptyResultFallsBackToOriginalName() {
        let calendar = Self.makeGregorianCalendar()
        let date = Self.makeUTCDate(year: 2026, month: 3, day: 7, hour: 9, minute: 5, second: 4)

        let emptyPatternFile = RenamePattern.apply("", name: "report.pdf", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(emptyPatternFile == "report.pdf")

        let spacesOnlyFile = RenamePattern.apply("    ", name: "report.pdf", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(spacesOnlyFile == "report.pdf")

        let emptyTokenExpansionFile = RenamePattern.apply("{parent}", name: "report.pdf", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(emptyTokenExpansionFile == "report.pdf")

        let emptyExtTokenOnExtensionless = RenamePattern.apply("{ext}", name: "README", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(emptyExtTokenOnExtensionless == "README")

        let emptyPatternFolder = RenamePattern.apply("", name: "ProjectDocs", isFolder: true, date: date, index: 1, parent: "", calendar: calendar)
        #expect(emptyPatternFolder == "ProjectDocs")

        let spacesOnlyFolder = RenamePattern.apply("   ", name: "ProjectDocs", isFolder: true, date: date, index: 1, parent: "", calendar: calendar)
        #expect(spacesOnlyFolder == "ProjectDocs")

        let emptyInputName = RenamePattern.apply("{name}", name: "", isFolder: false, date: date, index: 1, parent: "", calendar: calendar)
        #expect(emptyInputName == "")
    }

    // MARK: - Preview

    @Test func previewUsesOneBasedIndexFileModeAndEmptyParent() {
        let date = Self.makeUTCDate(year: 2026, month: 3, day: 7, hour: 12, minute: 30, second: 45)

        let emptyPreview = RenamePattern.preview("{name} {n:2}", names: [], date: date)
        #expect(emptyPreview.isEmpty)

        let numbered = RenamePattern.preview(
            "{name} {n:2}",
            names: ["alpha.jpg", "beta.png", "gamma.pdf"],
            date: date
        )
        #expect(numbered == ["alpha 01.jpg", "beta 02.png", "gamma 03.pdf"])

        let withParent = RenamePattern.preview(
            "{parent} {name} {n}",
            names: ["one.txt", "two.txt"],
            date: date
        )
        #expect(withParent == ["one 1.txt", "two 2.txt"])

        let dateNames = ["doc.pdf", "slide.key"]
        let datePreview = RenamePattern.preview("{date}_{time}_{name}_{n:3}", names: dateNames, date: date)
        let expectedFromApply = dateNames.enumerated().map { offset, fileName in
            RenamePattern.apply(
                "{date}_{time}_{name}_{n:3}",
                name: fileName,
                isFolder: false,
                date: date,
                index: offset + 1,
                parent: "",
                calendar: .current
            )
        }
        #expect(datePreview == expectedFromApply)
    }

    // MARK: - Concurrency & Determinism

    @Test func applyAndPreviewAreConcurrentlyDeterministic() async {
        let calendar = Self.makeGregorianCalendar()
        let date = Self.makeUTCDate(year: 2026, month: 3, day: 7, hour: 9, minute: 5, second: 4)
        let names = ["a.jpg", "b.png", "c.pdf"]

        let results = await withTaskGroup(of: (String, [String]).self) { group in
            for _ in 0..<16 {
                group.addTask {
                    let applied = RenamePattern.apply(
                        "{date} {parent} – {name} {n:3}",
                        name: "photo.heic",
                        isFolder: false,
                        date: date,
                        index: 4,
                        parent: "Trip/2026",
                        calendar: calendar
                    )
                    let previewed = RenamePattern.preview("{name} {n:2}", names: names, date: date)
                    return (applied, previewed)
                }
            }
            var collected: [(String, [String])] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        #expect(results.count == 16)
        for (applied, previewed) in results {
            #expect(applied == "2026-03-07 Trip-2026 – photo 004.heic")
            #expect(previewed == ["a 01.jpg", "b 02.png", "c 03.pdf"])
        }
    }
}
