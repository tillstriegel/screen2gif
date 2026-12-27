import Foundation
import Testing
@testable import Studio

struct SizeLimitTests {
    @Test(arguments: ["en_US", "de_DE", "fr_FR", "ar_EG"])
    func acceptsEitherDecimalSeparatorAndDisplaysLocalNumbers(_ region: String) throws {
        let style = SizeLimitFormat(locale: Locale(identifier: region))
        for value in ["0,5", "0.5", " 0.5 ", ".5", ",5"] {
            #expect(try style.parse(value) == 0.5)
        }
        for value in [0.000001, 0.005, 0.5, 5, 5000.25] {
            #expect(try style.parse(style.format(value)) == value)
        }
    }

    @Test func incompleteInputCannotTurnOffTheLimit() {
        let style = SizeLimitFormat()
        let invalid = ["", "0", "0,", "0.0", "0.0000001", "0.1234567", "-1",
                       "1.2.3", "1,23.4", "1e50", "5 MB", "9999999999999999"]
        for value in invalid {
            #expect(throws: (any Error).self) { try style.parse(value) }
        }
    }
}
