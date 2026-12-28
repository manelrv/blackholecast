import BlackholeCastObjC
import XCTest

final class ExceptionCatcherTests: XCTestCase {
    func testABlockThatDoesNotRaiseRunsOnceAndSucceeds() throws {
        var runs = 0
        try BHCExceptionCatcher.perform { runs += 1 }
        XCTAssertEqual(runs, 1)
    }

    func testARaisedNSExceptionBecomesAnNSErrorWithItsNameAndReason() {
        do {
            try BHCExceptionCatcher.perform {
                NSException(name: NSExceptionName("BHCTestException"), reason: "no format", userInfo: nil).raise()
            }
            XCTFail("expected an error")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, BHCExceptionErrorDomain)
            XCTAssertEqual(error.localizedDescription, "BHCTestException: no format")
            XCTAssertEqual(error.userInfo["name"] as? String, "BHCTestException")
            XCTAssertEqual(error.userInfo["reason"] as? String, "no format")
        }
    }

    func testAnExceptionWithoutAReasonStillYieldsAnError() {
        XCTAssertThrowsError(try BHCExceptionCatcher.perform {
            NSException(name: NSExceptionName("BHCNoReason"), reason: nil, userInfo: nil).raise()
        }) { XCTAssertEqual(($0 as NSError).localizedDescription, "BHCNoReason: ") }
    }

    func testTheCallerKeepsRunningAfterACatch() {
        XCTAssertThrowsError(try BHCExceptionCatcher.perform {
            NSException(name: NSExceptionName("BHCTestException"), reason: "x", userInfo: nil).raise()
        })
        XCTAssertNoThrow(try BHCExceptionCatcher.perform {})
    }
}
