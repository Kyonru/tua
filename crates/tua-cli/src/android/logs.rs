//! Retained and live Android logs share one package filter. UID selection
//! survives process restarts while the app stays installed.
use super::{apk, checked, io, package_uid, Device};
use crate::source_map::{load_traceback_maps, TracebackSourceMap};
use crate::traceback::remap_traceback_text;
use crate::CliError;
use std::io::{BufRead, BufReader, Write};
use std::path::Path;
use std::process::{Command, Stdio};

const FILTERS: &[&str] = &["-s", "SDL/APP", "LOVE", "AndroidRuntime", "libc:F"];

impl Device {
    pub(crate) fn logs(&self, pid: &str) -> Result<String, CliError> {
        let mut args = vec!["logcat", "-d", "--pid", pid];
        args.extend_from_slice(FILTERS);
        self.text(&args)
    }

    fn app_logcat(&self, id: &str) -> Result<Command, CliError> {
        if !apk::valid_id(id) {
            return Err(CliError::usage("invalid Android application identifier"));
        }
        let list = self.text(&["shell", "pm", "list", "packages", "-U", id])?;
        let uid = package_uid(&list, id).ok_or_else(|| {
            CliError::usage(format!(
                "{id} is not installed on {}. Use the same --name or --identifier as tua run.",
                self.serial
            ))
        })?;
        let mut logcat = self.command();
        logcat.arg("logcat").arg(format!("--uid={uid}"));
        Ok(logcat)
    }

    pub(crate) fn history(&self, id: &str) -> Result<String, CliError> {
        let bytes = checked(self.app_logcat(id)?.arg("-d").args(FILTERS))?;
        let logs = String::from_utf8_lossy(&bytes);
        Ok(format!(
            "{id} on {} (retained logs across launches)\n{}",
            self.serial,
            if logs.trim().is_empty() {
                "No retained game logs."
            } else {
                logs.trim()
            }
        ))
    }

    // Use the device clock. The host can have a different time, and polling
    // or clearing logcat would lose messages during the launch checks.
    pub(crate) fn timestamp(&self) -> Result<String, CliError> {
        let time = self.text(&["shell", "date", "+%s.%3N"])?;
        if !time.split_once('.').is_some_and(|(seconds, millis)| {
            !seconds.is_empty()
                && seconds.bytes().all(|b| b.is_ascii_digit())
                && millis.len() == 3
                && millis.bytes().all(|b| b.is_ascii_digit())
        }) {
            return Err(CliError::usage("could not read Android time for --follow"));
        }
        Ok(time)
    }

    pub(crate) fn follow(
        &self,
        id: &str,
        out: &Path,
        since: &str,
        intro: &str,
    ) -> Result<String, CliError> {
        let mut command = self.app_logcat(id)?;
        let maps = load_traceback_maps(out).unwrap_or_default();
        let mut output = std::io::stdout().lock();
        if !intro.is_empty() {
            writeln!(output, "{intro}").map_err(io)?;
        }
        writeln!(
            output,
            "Following {id} on {} from {since} (Ctrl+C to stop)",
            self.serial
        )
        .map_err(io)?;
        output.flush().map_err(io)?;
        let mut child = command
            .args(["-T", since])
            .args(FILTERS)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .spawn()
            .map_err(io)?;
        let input = BufReader::new(child.stdout.take().expect("piped logcat output"));
        let result = stream(input, &mut output, &maps);
        if result.is_err() {
            let _ = child.kill();
        }
        let status = child.wait().map_err(io)?;
        result.map_err(io)?;
        if !status.success() {
            return Err(CliError::usage(format!(
                "logcat on {} ended with {status}",
                self.serial
            )));
        }
        Ok(format!("Log stream ended on {}", self.serial))
    }
}

fn stream(
    mut reader: impl BufRead,
    mut output: impl Write,
    maps: &[TracebackSourceMap],
) -> std::io::Result<()> {
    let mut line = Vec::new();
    while reader.read_until(b'\n', &mut line)? != 0 {
        let text = String::from_utf8_lossy(&line);
        let mapped = remap_traceback_text(&text, maps);
        output.write_all(mapped.as_bytes())?;
        output.flush()?;
        line.clear();
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn live_messages_preserve_prefixes_and_remap_each_trace_line() {
        let maps = [TracebackSourceMap {
            generated: "build/main.lua".into(),
            source: "src/main.tua".into(),
            lines: [(3, 7)].into_iter().collect(),
        }];
        let input =
            b"I SDL/APP : [LOVE] Error: main.lua:3: failed\n\tmain.lua:3: in draw\n\xff\nlast";
        let mut output = Vec::new();
        stream(&input[..], &mut output, &maps).unwrap();
        assert_eq!(String::from_utf8(output).unwrap(), "I SDL/APP : [LOVE] Error: src/main.tua:7 (generated main.lua:3): failed\n\tsrc/main.tua:7 (generated main.lua:3): in draw\n\u{fffd}\nlast");
    }
}
