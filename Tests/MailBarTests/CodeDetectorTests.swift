import XCTest
@testable import MailBar

final class CodeDetectorTests: XCTestCase {
    private func code(_ subject: String, _ text: String) -> String? {
        CodeDetector.code(subject: subject, text: text)
    }

    func testFindsCodes() {
        XCTAssertEqual(code("Your verification code", "Your verification code is 482913. It expires in 10 minutes."), "482913")
        XCTAssertEqual(code("Codice di verifica", "Il tuo codice di verifica è 123 456."), "123456")
        XCTAssertEqual(code("Accesso", "Usa il codice 774411 per completare l'accesso."), "774411")
        XCTAssertEqual(code("G-123456 is your verification code", ""), "123456")
        XCTAssertEqual(code("Sign in", "Enter this one-time passcode to continue:\n\n8842\n\nIt is valid for 5 minutes."), "8842")
        XCTAssertEqual(code("Two-factor authentication", "Code: 550-121"), "550121")
    }

    func testPicksTheNumberTheTextCallsACode() {
        XCTAssertEqual(code("Order #99887766", "Thanks for order 99887766. Your login code: 4821"), "4821")
        XCTAssertEqual(code("Your code", "Request made on 12/10/2026 at 10:42. Your security code is 905512."), "905512")
    }

    func testLeavesOtherNumbersAlone() {
        XCTAssertNil(code("Your order has shipped", "Order 12345678 is on its way."))
        XCTAssertNil(code("Offerta", "Usa il codice sconto 202020 entro domenica."))
        XCTAssertNil(code("Security alert", "We sent a verification email to you. Copyright 2025 Example Inc."))
        XCTAssertNil(code("Your one-time payment", "We received €1500 for invoice 20261209."))
        XCTAssertNil(code("Verifica il numero", "Chiamaci al tel. 0549 123456 per la verifica."))
        XCTAssertNil(code("Meeting notes", "See you at 1430 in room 2210."))
        XCTAssertNil(code("Verification", "Version 10.15.7 is required, build 123456789012."))
    }

    func testOnlyTheStartOfTheMessageCounts() {
        let filler = String(repeating: "Lorem ipsum dolor sit amet. ", count: 40)
        XCTAssertNil(code("Newsletter", filler + "Your verification code is 482913."))
    }
}
