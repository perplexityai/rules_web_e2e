//! Forward child output a line at a time, so a credential split across writes never reaches a log.

use std::io::{BufRead, BufReader, Read, Write};
use std::sync::mpsc::{Receiver, channel};
use std::thread;

const REDACTED: &[u8] = b"[redacted sensitive HTTP header]\n";

/// The receiver disconnects when the stream ends.
pub fn forward(
    source: impl Read + Send + 'static,
    mut sink: impl Write + Send + 'static,
) -> Receiver<()> {
    let (done, ended) = channel();
    thread::spawn(move || {
        let _done = done;
        let mut reader = BufReader::new(source);
        let mut line = Vec::new();
        while matches!(reader.read_until(b'\n', &mut line), Ok(length) if length > 0) {
            if line.last() != Some(&b'\n') {
                line.push(b'\n');
            }
            let text = if is_sensitive(&String::from_utf8_lossy(&line)) {
                REDACTED
            } else {
                &line
            };
            // Keep draining after a closed sink, or the child blocks on a full pipe.
            let _ = sink.write_all(text).and_then(|()| sink.flush());
            line.clear();
        }
    });
    ended
}

fn is_sensitive(line: &str) -> bool {
    let plain = without_colors(line).to_ascii_lowercase();
    if ["__secure-next-auth.session-token=", "cf_authorization="]
        .iter()
        .any(|token| plain.contains(token))
    {
        return true;
    }
    ["cookie", "authorization"].iter().any(|name| {
        plain.match_indices(name).any(|(index, _)| {
            let rest = &plain[index + name.len()..];
            let rest = rest.strip_prefix(['"', '\'']).unwrap_or(rest);
            rest.trim_start().starts_with(':')
        })
    })
}

fn without_colors(line: &str) -> String {
    let mut plain = String::with_capacity(line.len());
    let mut rest = line;
    while let Some(start) = rest.find("\x1b[") {
        plain.push_str(&rest[..start]);
        let code = &rest[start + 2..];
        let end = code
            .find(|c: char| !c.is_ascii_digit() && c != ';')
            .unwrap_or(code.len());
        if code[end..].starts_with('m') {
            rest = &code[end + 1..];
        } else {
            plain.push_str("\x1b[");
            rest = code;
        }
    }
    plain + rest
}

#[cfg(test)]
#[path = "output.test.rs"]
mod tests;
