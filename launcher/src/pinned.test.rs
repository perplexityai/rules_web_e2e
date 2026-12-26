use super::*;

const LOADER: &str = "lib/ld-linux-x86-64.so.2";

fn elf(machine: u8) -> Vec<u8> {
    let mut header = b"\x7fELF\x02\x01\x01".to_vec();
    header.resize(18, 0);
    header.extend([machine, 0]);
    header
}

struct Runtime(PathBuf);

impl Runtime {
    fn new() -> Self {
        let root = crate::scratch::create("pinned-").unwrap();
        for directory in ["lib", "chromium"] {
            fs::create_dir(root.join(directory)).unwrap();
        }
        fs::write(root.join(LOADER), elf(62)).unwrap();
        fs::write(root.join("chromium/chrome"), elf(62)).unwrap();
        fs::write(root.join("chromium/icudtl.dat"), "data").unwrap();
        Self(root)
    }

    fn create(&self) -> Result<PathBuf> {
        create(
            &self.0.join("it's pinned"),
            &Pinned {
                label: "//browser:runtime",
                root: &self.0,
                loader: LOADER,
                executable: &self.0.join("chromium/chrome"),
                libraries: &[self.0.join("lib")],
            },
        )
    }
}

impl Drop for Runtime {
    fn drop(&mut self) {
        crate::scratch::remove(&self.0).unwrap();
    }
}

#[test]
fn the_loader_is_copied_beside_links_to_the_bundle() {
    let runtime = Runtime::new();
    let launcher = runtime.create().unwrap();
    let bundle = launcher.with_file_name("bundle");
    let loader = bundle.join("ld-linux-x86-64.so.2");
    assert!(fs::symlink_metadata(&loader).unwrap().is_file());
    assert_eq!(fs::read(&loader).unwrap(), elf(62));
    for name in ["chrome", "icudtl.dat"] {
        assert_eq!(
            fs::read_link(bundle.join(name)).unwrap(),
            runtime.0.join("chromium").join(name)
        );
    }
}

/// Runs the real scripts with a loader that prints its arguments.
#[test]
fn both_scripts_start_the_browser_through_the_loader() {
    let runtime = Runtime::new();
    let launcher = runtime.create().unwrap();
    let bundle = launcher.with_file_name("bundle");
    let loader = bundle.join("ld-linux-x86-64.so.2");
    fs::remove_file(&loader).unwrap();
    script(&loader, b"", &["printf".as_ref(), "%s\\n".as_ref()]).unwrap();
    let zygote = launcher.with_file_name("launch-zygote");
    let expected = [
        "--library-path".into(),
        runtime.0.join("lib").display().to_string(),
        bundle.join("chrome").display().to_string(),
        format!("--browser-subprocess-path={}", launcher.display()),
        format!("--zygote-cmd-prefix={}", zygote.display()),
        "--type=a b".into(),
    ];
    for (program, args) in [
        (&launcher, vec!["--type=a b"]),
        (&zygote, vec!["/proc/self/exe", "--type=a b"]),
    ] {
        let output = std::process::Command::new(program)
            .args(args)
            .output()
            .unwrap();
        let output = String::from_utf8(output.stdout).unwrap();
        assert_eq!(output.lines().collect::<Vec<_>>(), expected);
    }
}

#[test]
fn an_unusable_loader_names_the_runtime_and_creates_nothing() {
    type Replace = fn(&Path);
    let cases: [(&str, Replace); 4] = [
        ("does not exist", |_| {}),
        ("is not a file", |loader| fs::create_dir(loader).unwrap()),
        ("is not an ELF file", |loader| {
            fs::write(loader, "#!/bin/bash\necho not a loader\n").unwrap()
        }),
        ("different architecture", |loader| {
            fs::write(loader, elf(183)).unwrap()
        }),
    ];
    for (problem, replace) in cases {
        let runtime = Runtime::new();
        let loader = runtime.0.join(LOADER);
        fs::remove_file(&loader).unwrap();
        replace(&loader);
        let error = runtime.create().unwrap_err().to_string();
        for part in ["//browser:runtime", LOADER, problem] {
            assert!(error.contains(part), "{error}");
        }
        assert!(!runtime.0.join("it's pinned").exists());
    }
}
