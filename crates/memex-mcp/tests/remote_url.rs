//! WI #208 (R8; Spec #197 R57; ruling D11): the one `--remote` URL check,
//! shared by `memex serve --remote` (`/vaults/<name>/mcp`) and `memex
//! backup --remote` (`/vaults/<name>`).

use memex_mcp::remote_url::{check_mcp, check_vault};

#[test]
fn remote_url_accepts_exactly_the_vault_shapes_and_never_echoes_the_url() {
    let long = "a".repeat(64);
    let ok = check_vault("http://127.0.0.1:7878/vaults/my_notes-2").unwrap();
    assert_eq!(ok.vault, "my_notes-2");
    assert_eq!(ok.origin, "http://127.0.0.1:7878");
    assert_eq!(
        ok.endpoint("api/v1/backup/download").as_str(),
        "http://127.0.0.1:7878/vaults/my_notes-2/api/v1/backup/download"
    );
    let secure = check_vault("https://nas.example/vaults/notes").unwrap();
    assert_eq!(secure.origin, "https://nas.example");
    assert_eq!(
        secure.endpoint("api/v1/info").as_str(),
        "https://nas.example/vaults/notes/api/v1/info"
    );
    assert_eq!(
        check_vault(&format!("http://h/vaults/{long}"))
            .unwrap()
            .vault,
        long
    );
    let mcp = check_mcp("http://127.0.0.1:7878/vaults/notes/mcp").unwrap();
    assert_eq!(mcp.vault, "notes");
    assert_eq!(mcp.url.path(), "/vaults/notes/mcp");
    assert_eq!(
        mcp.endpoint("api/v1/info").as_str(),
        "http://127.0.0.1:7878/vaults/notes/api/v1/info"
    );

    for bad in [
        "",
        "nas/vaults/notes",
        "file:///vaults/notes",
        "ftp://h/vaults/notes",
        "http://h/vaults/notes/mcp",
        "http://h/vaults/",
        "http://h/vaults",
        "http://h/vaults/notes/",
        "http://h/prefix/vaults/notes",
        "http://h/vaults/a/b",
        "http://h/vaults/no%20way",
        "http://h/vaults/not.ok",
        "http://u:secret-pw@h/vaults/notes",
        "http://secret-user@h/vaults/notes",
        "http://h/vaults/notes#frag",
        "http://h/vaults/notes?x=secret-q",
        "http://h/",
        &format!("http://h/vaults/{}", "a".repeat(65)),
    ] {
        let err = check_vault(bad).expect_err(bad);
        assert!(!err.is_empty(), "{bad}");
        assert!(
            !err.contains("secret"),
            "{bad}: never echoes the URL: {err}"
        );
    }
    for bad in [
        "http://h/vaults/notes",
        "http://h/vaults/notes/mcp/",
        "http://h/vaults//mcp",
        "http://h/vaults/notes/api",
        "http://u:secret-pw@h/vaults/notes/mcp",
    ] {
        let err = check_mcp(bad).expect_err(bad);
        assert!(!err.contains("secret"), "{bad}: {err}");
    }
    // The shape named in a message is the shape checked.
    assert!(check_vault("http://h/x")
        .unwrap_err()
        .contains("/vaults/<name>"));
    assert!(check_mcp("http://h/x")
        .unwrap_err()
        .contains("/vaults/<name>/mcp"));
}
