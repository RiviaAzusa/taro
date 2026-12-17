import XCTest
@testable import MarkdownHelpers

final class CodeLanguageCatalogTests: XCTestCase {
    func testCatalogCoversLowlightCommonLanguagesAndPlainText() {
        XCTAssertEqual(CodeLanguageCatalog.all.first, CodeLanguageChoice(value: "", title: "Plain Text"))
        let values = Set(CodeLanguageCatalog.all.map(\.value))
        let expected = [
            "bash", "c", "cpp", "csharp", "css", "diff", "go", "graphql", "html", "xml",
            "ini", "java", "javascript", "json", "kotlin", "less", "lua", "makefile", "markdown",
            "objectivec", "perl", "php", "python", "r", "ruby", "rust", "scss", "shell", "sql",
            "swift", "typescript", "vbnet", "wasm", "yaml",
        ]
        XCTAssertTrue(Set(expected).isSubset(of: values))
    }

    func testFilteringTrimsAndMatchesCaseInsensitively() {
        XCTAssertEqual(CodeLanguageCatalog.choices(matching: "  PYTH  ").map(\.value), ["python"])
        XCTAssertEqual(CodeLanguageCatalog.choices(matching: "script").map(\.value), ["javascript", "typescript"])
        XCTAssertEqual(CodeLanguageCatalog.choices(matching: "plain").map(\.value), [""])
        XCTAssertTrue(CodeLanguageCatalog.choices(matching: "not-a-language").isEmpty)
        XCTAssertEqual(CodeLanguageCatalog.choices(matching: " ").count, CodeLanguageCatalog.all.count)
    }

    func testCatalogLocatesCurrentLanguageAndKeepsItOnEmptyReturn() throws {
        let pythonRow = try XCTUnwrap(CodeLanguageCatalog.row(forLanguage: "python", in: CodeLanguageCatalog.all))
        XCTAssertEqual(CodeLanguageCatalog.all[pythonRow].value, "python")
        XCTAssertEqual(CodeLanguageCatalog.row(forLanguage: "PYTHON", in: CodeLanguageCatalog.all), pythonRow)
        XCTAssertEqual(CodeLanguageCatalog.row(forLanguage: "custom-language", in: CodeLanguageCatalog.all), nil)

        XCTAssertEqual(CodeLanguageCatalog.confirmedLanguage(
            searchText: " ", explicitlySelected: nil, fallbackLanguage: "python"), "python")
        XCTAssertEqual(CodeLanguageCatalog.confirmedLanguage(
            searchText: "go", explicitlySelected: nil, fallbackLanguage: "python"), "go")
    }

    func testReturnAcceptsCustomInputUnlessArrowKeysMadeAnExplicitChoice() {
        XCTAssertEqual(CodeLanguageCatalog.confirmedLanguage(searchText: "  my-language  ", explicitlySelected: nil), "my-language")
        XCTAssertEqual(CodeLanguageCatalog.confirmedLanguage(searchText: "py", explicitlySelected: nil), "py")
        XCTAssertEqual(CodeLanguageCatalog.confirmedLanguage(searchText: "py", explicitlySelected: "python"), "python")
        XCTAssertEqual(CodeLanguageCatalog.confirmedLanguage(searchText: "py", explicitlySelected: ""), "")
        XCTAssertEqual(CodeLanguageCatalog.confirmedLanguage(searchText: " ", explicitlySelected: nil), "")
    }
}
