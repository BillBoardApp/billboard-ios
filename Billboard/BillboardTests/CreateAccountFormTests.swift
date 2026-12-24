import XCTest
@testable import Billboard

/// The sign-up form after the age question (`AgeQuestionTests`). While Create account is disabled, the line under it
/// names the first thing still missing, top to bottom (spec 3.16, 4.11), and the button is enabled exactly when there is
/// no such line.
@MainActor
final class CreateAccountFormTests: XCTestCase {
    private func canSubmit(
        email: String = "you@example.com",
        password: String = "Placeholder-1",
        confirmPassword: String = "Placeholder-1",
        isBusy: Bool = false
    ) -> Bool {
        CreateAccountForm.createAccountButton(
            email: email,
            password: password,
            confirmPassword: confirmPassword,
            isBusy: isBusy
        ).isEnabled
    }

    private func hint(
        email: String = "you@example.com",
        password: String = "Placeholder-1",
        confirmPassword: String = "Placeholder-1"
    ) -> String? {
        CreateAccountForm.hint(
            email: email,
            password: password,
            confirmPassword: confirmPassword
        )
    }

    func testEveryFieldGates() {
        XCTAssertTrue(canSubmit())
        XCTAssertFalse(canSubmit(email: ""))
        XCTAssertFalse(canSubmit(email: "you@example"))
        XCTAssertFalse(canSubmit(password: "", confirmPassword: ""))
        XCTAssertFalse(canSubmit(password: "placeholder", confirmPassword: "placeholder"), "the requirements gate too")
        XCTAssertFalse(canSubmit(confirmPassword: "Placeholder-2"))
        XCTAssertFalse(canSubmit(isBusy: true))
    }

    /// The lines word for word, in the order the form asks for them.
    func testHintsWalkTheFormTopToBottom() {
        XCTAssertEqual(hint(email: "", password: "", confirmPassword: ""), "Add your email and a password to continue.")
        XCTAssertEqual(hint(email: " "), "Add your email to continue.")
        XCTAssertEqual(hint(email: "you", password: ""), "Add your full email, like you@example.com, to continue.")
        XCTAssertEqual(hint(password: "", confirmPassword: ""), "Add a password to continue.")
        XCTAssertEqual(
            hint(password: "placeholder", confirmPassword: "placeholder"),
            "Use a password that meets the requirements above to continue."
        )
        XCTAssertEqual(hint(confirmPassword: ""), "Confirm your password to continue.")
        XCTAssertEqual(hint(confirmPassword: "Placeholder-2"), "Make both passwords match to continue.")
        XCTAssertNil(hint())
    }

    /// Every combination of the form's states: each one that disables the button has the right line, each one
    /// that enables it has none, and busy (loading, no hint shown) is never enabled.
    func testEveryStateHasTheRightHintAndHintIsNilExactlyWhenEnabled() {
        enum Email { case missing, incomplete, complete }
        enum Password { case missing, unmet, met }
        let emails: [(String, Email)] = [
            ("", .missing), ("   ", .missing), ("\n", .missing),
            ("you", .incomplete), ("you@example", .incomplete), ("you@", .incomplete), ("@example", .incomplete),
            ("you@example.com", .complete), ("  you@example.com  ", .complete), ("a@b.example", .complete)
        ]
        let passwords: [(String, Password)] = [
            ("", .missing),
            ("Pl-1", .unmet), ("placeholder-1", .unmet), ("PLACEHOLDER-1", .unmet), ("Placeholder-x", .unmet),
            ("Placeholder1", .unmet), ("placeholder", .unmet),
            ("Placeholder-1", .met), ("Another#Pass2", .met), ("Long enough 9", .met)
        ]

        var seen: Set<String?> = []
        var count = 0
        for (email, emailState) in emails {
            for (password, passwordState) in passwords {
                for confirmation in ["", password, password + "x", "Placeholder-1"] {
                    let expected: String?
                    if emailState == .missing, passwordState == .missing {
                        expected = "Add your email and a password to continue."
                    } else if emailState == .missing {
                        expected = "Add your email to continue."
                    } else if emailState == .incomplete {
                        expected = "Add your full email, like you@example.com, to continue."
                    } else if passwordState == .missing {
                        expected = "Add a password to continue."
                    } else if passwordState == .unmet {
                        expected = "Use a password that meets the requirements above to continue."
                    } else if confirmation.isEmpty {
                        expected = "Confirm your password to continue."
                    } else if confirmation != password {
                        expected = "Make both passwords match to continue."
                    } else {
                        expected = nil
                    }

                    let state = "email \(email.debugDescription), password \(password.debugDescription), "
                        + "confirmation \(confirmation.debugDescription)"
                    let actual = hint(
                        email: email,
                        password: password,
                        confirmPassword: confirmation
                    )
                    let enabled = canSubmit(
                        email: email,
                        password: password,
                        confirmPassword: confirmation
                    )
                    let button = CreateAccountForm.createAccountButton(
                        email: email,
                        password: password,
                        confirmPassword: confirmation,
                        isBusy: false
                    )
                    XCTAssertEqual(actual, expected, state)
                    XCTAssertEqual(button.missing, actual, state)
                    XCTAssertEqual(actual == nil, enabled, "hint nil <=> enabled: \(state)")
                    XCTAssertFalse(
                        canSubmit(
                            email: email,
                            password: password,
                            confirmPassword: confirmation,
                            isBusy: true
                        ),
                        "busy: \(state)"
                    )
                    seen.insert(actual)
                    count += 1
                }
            }
        }
        XCTAssertEqual(count, emails.count * passwords.count * 4)
        XCTAssertEqual(seen.count, 8, "every line and the enabled state are reached: \(seen)")
    }

    /// The code step's Confirm says the code is missing until one is typed.
    func testCodeStepHint() {
        for code in ["", " ", "\n"] {
            XCTAssertEqual(CreateAccountForm.codeHint(code: code), "Add the code to continue.")
            XCTAssertEqual(
                CreateAccountForm.confirmButton(code: code, isBusy: false),
                FormButtonState(missing: "Add the code to continue.", isBusy: false)
            )
            XCTAssertFalse(CreateAccountForm.confirmButton(code: code, isBusy: false).isEnabled)
        }
        for code in ["123456", " 1 "] {
            XCTAssertNil(CreateAccountForm.codeHint(code: code))
            XCTAssertTrue(CreateAccountForm.confirmButton(code: code, isBusy: false).isEnabled)
            XCTAssertFalse(CreateAccountForm.confirmButton(code: code, isBusy: true).isEnabled)
        }
    }

    func testEmailNeedsAnAtAndADotAfterIt() {
        for valid in ["you@example.com", " you@example.com\n", "a@b.c", "you@mail.example.org"] {
            XCTAssertTrue(CreateAccountForm.isValidEmail(valid), valid)
        }
        for invalid in ["", " ", "you", "you@", "you@example", "you.name@example", "@"] {
            XCTAssertFalse(CreateAccountForm.isValidEmail(invalid), invalid)
        }
    }
}
