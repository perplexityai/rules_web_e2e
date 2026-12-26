use super::*;

#[test]
fn only_glibc_comes_from_the_worker() {
    for name in [
        "libc.so.6",
        "libm.so.6",
        "ld-linux-x86-64.so.2",
        "libnss_files.so.2",
    ] {
        assert!(is_glibc(name), "{name}");
    }
    // Mozilla NSS shares a prefix with glibc's name-service modules.
    for name in [
        "libnss3.so",
        "libnssutil3.so",
        "libfreetype.so.6",
        "libcap.so.2",
        "libnss_sss.so.2",
    ] {
        assert!(!is_glibc(name), "{name}");
    }
}

#[test]
fn a_library_the_worker_also_has_still_comes_from_the_runtime() {
    let root = crate::scratch::create("libraries-").unwrap();
    let bundle = root.join("lib");
    fs::create_dir(&bundle).unwrap();
    for name in [
        "libfreetype.so.6",
        "libc.so.6",
        "libabsent_from_worker.so.1",
        "notes.txt",
    ] {
        fs::write(bundle.join(name), name).unwrap();
    }
    let linked = root.join("linked");
    create(&linked, std::slice::from_ref(&bundle)).unwrap();
    assert_eq!(
        fs::read_link(linked.join("libfreetype.so.6")).unwrap(),
        bundle.join("libfreetype.so.6")
    );
    assert!(!linked.join("notes.txt").exists());
    if let Some(worker) = worker_library("libc.so.6") {
        assert_eq!(fs::read_link(linked.join("libc.so.6")).unwrap(), worker);
    }
    crate::scratch::remove(&root).unwrap();
}
