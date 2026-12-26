//! Playwright selection flags. Managed paths, reporters and sharding stay owned by Bazel.

use crate::Result;

#[derive(Default)]
pub struct Bazel {
    pub filter: Option<String>,
    /// One-based index and total.
    pub shard: Option<(u32, u32)>,
}

impl Bazel {
    pub fn from_env(get: impl Fn(&str) -> Option<String>) -> Result<Self> {
        let shard = match (get("TEST_TOTAL_SHARDS"), get("TEST_SHARD_INDEX")) {
            (None, None) => None,
            (total, index) => {
                let number = |value: Option<String>| value.and_then(|v| v.parse::<u32>().ok());
                match (number(total), number(index)) {
                    (Some(total), Some(index)) if index < total => Some((index + 1, total)),
                    _ => return Err("Invalid Bazel test shard".into()),
                }
            }
        };
        Ok(Self {
            filter: get("TESTBRIDGE_TEST_ONLY").filter(|value| !value.is_empty()),
            shard,
        })
    }
}

fn names_flag(arg: &str, flag: &str) -> bool {
    arg.strip_prefix(flag)
        .is_some_and(|rest| rest.is_empty() || rest.starts_with('='))
}

fn spec_pattern(file: &str) -> String {
    let stem = file.strip_suffix(".js").unwrap_or(file);
    let mut pattern = String::new();
    for character in stem.chars() {
        if ".*+?^${}()|[]\\".contains(character) {
            pattern.push('\\');
        }
        pattern.push(character);
    }
    // Playwright filters both loaded modules and source-mapped test locations.
    pattern + "\\.(?:js|ts|tsx)$"
}

pub fn arguments(
    visual: bool,
    args: &[String],
    tests: &[String],
    bazel: &Bazel,
) -> Result<Vec<String>> {
    let mut result = Vec::new();
    if let Some(filter) = &bazel.filter {
        if args.iter().any(|arg| names_flag(arg, "--grep")) {
            return Err("Use either --test_filter or --grep, not both".into());
        }
        result.extend(["--grep".to_owned(), filter.clone()]);
    }
    if let Some((index, total)) = bazel.shard {
        if args.iter().any(|arg| names_flag(arg, "--shard")) {
            return Err("Bazel owns test sharding; remove --shard".into());
        }
        result.push(format!("--shard={index}/{total}"));
    }
    if visual {
        if !args.is_empty() {
            return Err(
                "Filtered visual runs are unsupported: run the full target to preserve all baselines"
                    .into(),
            );
        }
        return Ok(result);
    }
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        if arg == "--pass-with-no-tests" {
            result.push(arg.clone());
            continue;
        }
        if !arg.starts_with('-') {
            let stem = [".spec.ts", ".spec.tsx"]
                .iter()
                .find_map(|suffix| arg.strip_suffix(suffix));
            let file = stem.map_or_else(|| arg.clone(), |stem| format!("{stem}.spec.js"));
            let nested = format!("/{file}");
            if !tests
                .iter()
                .any(|test| *test == file || test.ends_with(&nested))
            {
                return Err(format!("Spec selector is not a declared test input: {arg}").into());
            }
            result.push(spec_pattern(&file));
            continue;
        }
        let (flag, value) = match arg.split_once('=') {
            Some((flag, value)) => (flag, Some(value)),
            None => (arg.as_str(), None),
        };
        if !["--grep", "--grep-invert", "--project", "--shard"].contains(&flag) {
            return Err(format!(
                "Unsupported E2E argument: {arg}; use --grep, --grep-invert, --project, or --shard"
            )
            .into());
        }
        result.push(arg.clone());
        let missing = || format!("Missing value for {flag}");
        match value {
            Some("") => return Err(missing().into()),
            Some(_) => {}
            None => {
                let value = args
                    .next()
                    .filter(|value| !value.is_empty() && !value.starts_with("--"))
                    .ok_or_else(missing)?;
                result.push(value.clone());
            }
        }
    }
    Ok(result)
}

#[cfg(test)]
#[path = "selection.test.rs"]
mod tests;
