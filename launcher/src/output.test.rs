use super::is_sensitive;

#[test]
fn credentials_are_redacted_and_prose_is_not() {
    for line in [
        "Set-Cookie: a=b",
        "\"authorization\" : \"Bearer x\"",
        "co\x1b[31mokie\x1b[0m: a=b",
        "x __Secure-next-auth.session-token=abc",
        "CF_Authorization=abc",
    ] {
        assert!(is_sensitive(line), "{line}");
    }
    for line in [
        "cookie banner is visible",
        "authorization failed",
        "\x1b[32mok\x1b[0m",
    ] {
        assert!(!is_sensitive(line), "{line}");
    }
}
