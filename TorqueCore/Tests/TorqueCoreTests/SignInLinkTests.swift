import XCTest
@testable import TorqueCore

final class SignInLinkTests: XCTestCase {
    private let host = "abc.supabase.co"
    func testUnusedLink() {
        XCTAssertEqual(SignInLink("https://abc.supabase.co/auth/v1/verify?token=0a1b2c3d4e5f&type=signup&redirect_to=http://localhost:3000", host: host), .hash(type: "signup", token: "0a1b2c3d4e5f"))
        XCTAssertEqual(SignInLink("Confirm: <https://abc.supabase.co/auth/v1/verify?token=pkce_0a1b2c3d&type=magiclink> danke", host: host), .hash(type: "magiclink", token: "pkce_0a1b2c3d"))
    }
    func testUsedLink() {
        XCTAssertEqual(SignInLink("http://localhost:3000/#access_token=ey.a.b&expires_in=3600&refresh_token=v1abcdefgh&token_type=bearer&type=signup", host: host), .session(refresh: "v1abcdefgh"))
        XCTAssertEqual(SignInLink("torque://auth#access_token=x&refresh_token=v1abcdefgh", host: host), .session(refresh: "v1abcdefgh"))
        XCTAssertEqual(SignInLink("http://localhost:3000/#error=access_denied&error_code=otp_expired&error_description=Email+link+is+invalid", host: host), .dead)
    }
    func testStrangers() {
        XCTAssertNil(SignInLink("https://evil.example/auth/v1/verify?token=0a1b2c3d4e5f&type=signup", host: host))
        XCTAssertNil(SignInLink("http://abc.supabase.co/auth/v1/verify?token=0a1b2c3d4e5f&type=signup", host: host))
        XCTAssertNil(SignInLink("https://evil.example/#refresh_token=v1abcdefgh", host: host))
        XCTAssertNil(SignInLink("https://abc.supabase.co/auth/v1/verify?token=0a1b2c3d4e5f&type=email_change", host: host))
        XCTAssertNil(SignInLink("123456", host: host))
    }
}
