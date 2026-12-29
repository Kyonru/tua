//! Android debug builds and explicit, serial-scoped ADB operations.
mod apk;
use crate::{package::PackageOptions, CliError};
pub(crate) use apk::build_apk;
use std::fs::File;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::Duration;

fn io(e: std::io::Error) -> CliError {
    CliError::usage(format!("Android: {e}"))
}

fn sdk() -> Result<PathBuf, CliError> {
    std::env::var_os("ANDROID_HOME")
        .or_else(|| std::env::var_os("ANDROID_SDK_ROOT"))
        .map(PathBuf::from)
        .filter(|p| p.is_absolute() && p.is_dir())
        .ok_or_else(|| CliError::usage("set ANDROID_HOME to the absolute Android SDK directory"))
}

fn checked(command: &mut Command) -> Result<Vec<u8>, CliError> {
    let tool = command.get_program().to_string_lossy().into_owned();
    let result = command
        .stdin(Stdio::null())
        .output()
        .map_err(|e| CliError::usage(format!("cannot run {tool}: {e}")))?;
    if !result.status.success() {
        return Err(CliError::usage(format!(
            "{tool} failed ({}): {}{}",
            result.status,
            String::from_utf8_lossy(&result.stderr),
            String::from_utf8_lossy(&result.stdout)
        )));
    }
    Ok(result.stdout)
}

fn choose(list: &str, requested: Option<&str>) -> Result<String, CliError> {
    let online = list
        .lines()
        .filter_map(|line| {
            let (serial, state) = line.split_once('\t')?;
            (state.trim() == "device").then_some(serial)
        })
        .collect::<Vec<_>>();
    match (requested, online.as_slice()) {
        (Some(s), _) if online.contains(&s) => Ok(s.into()),
        (None, [s]) => Ok((*s).into()),
        _ => Err(CliError::usage(format!(
            "connect and authorize one Android device or select it with --device SERIAL\n{list}"
        ))),
    }
}

pub(crate) fn remap(logs: &str, out: &Path) -> String {
    let maps = crate::source_map::load_traceback_maps(out).unwrap_or_default();
    crate::traceback::remap_traceback_text(logs, &maps)
}

fn package_uid(list: &str, id: &str) -> Option<u32> {
    let prefix = format!("package:{id} uid:");
    list.lines()
        .find_map(|line| line.strip_prefix(&prefix)?.trim().parse().ok())
}

pub(crate) fn failed(logs: &str) -> bool {
    ["[LOVE] Error:", "FATAL EXCEPTION:", "Fatal signal "]
        .iter()
        .any(|marker| logs.contains(marker))
}

pub(crate) struct Device {
    adb: PathBuf,
    pub(crate) serial: String,
}

impl Device {
    pub(crate) fn select(serial: Option<&str>) -> Result<Self, CliError> {
        let adb = sdk()?.join("platform-tools/adb");
        let list = checked(Command::new(&adb).arg("devices"))?;
        Ok(Self {
            adb,
            serial: choose(&String::from_utf8_lossy(&list), serial)?,
        })
    }
    pub(crate) fn command(&self) -> Command {
        let mut command = Command::new(&self.adb);
        command.args(["-s", &self.serial]);
        command
    }
    pub(crate) fn text(&self, args: &[&str]) -> Result<String, CliError> {
        Ok(
            String::from_utf8_lossy(&checked(self.command().args(args))?)
                .trim()
                .to_owned(),
        )
    }
    pub(crate) fn install(&self, apk: &Path, replace: bool) -> Result<(), CliError> {
        let mut cmd = self.command();
        cmd.args(["install", "--no-incremental"]);
        if replace {
            cmd.arg("-r");
        }
        checked(cmd.arg(apk))?;
        Ok(())
    }
    pub(crate) fn launch(&self, id: &str) -> Result<(), CliError> {
        let response = self.text(&[
            "shell",
            "am",
            "start",
            "-W",
            "-n",
            &format!("{id}/org.love2d.android.GameActivity"),
        ])?;
        if !response.lines().any(|s| s.trim() == "Status: ok") {
            return Err(CliError::usage(format!(
                "Android launch failed: {response}"
            )));
        }
        Ok(())
    }
    pub(crate) fn pid(&self, id: &str) -> Result<String, CliError> {
        let value = self.text(&["shell", "pidof", "-s", id])?;
        value
            .parse::<u32>()
            .map_err(|_| CliError::usage(format!("{id} is no longer running")))?;
        Ok(value)
    }
    pub(crate) fn logs(&self, pid: &str) -> Result<String, CliError> {
        self.text(&[
            "logcat",
            "-d",
            "--pid",
            pid,
            "-s",
            "SDL/APP",
            "LOVE",
            "AndroidRuntime",
            "libc:F",
        ])
    }
    pub(crate) fn history(&self, id: &str) -> Result<String, CliError> {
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
        let logs = self.text(&[
            "logcat",
            "-d",
            &format!("--uid={uid}"),
            "-s",
            "SDL/APP",
            "LOVE",
            "AndroidRuntime",
            "libc:F",
        ])?;
        Ok(format!(
            "{id} on {} (retained logs across launches)\n{}",
            self.serial,
            if logs.is_empty() {
                "No retained game logs."
            } else {
                &logs
            }
        ))
    }
    pub(crate) fn run(
        &self,
        apk: &Path,
        id: &str,
        options: &PackageOptions,
        out: &Path,
    ) -> Result<String, CliError> {
        if options.screenshot.as_ref().is_some_and(|p| p.exists()) {
            return Err(CliError::usage("--screenshot requires a new file"));
        }
        self.install(apk, true)?;
        self.launch(id)?;
        let pid = self.pid(id).map_err(|_| {
            let logs = self.history(id).unwrap_or_default();
            CliError::usage(format!("{id} exited during launch\n{}", remap(&logs, out)))
        })?;
        let mut message = format!("started {id} on {} (pid {pid})", self.serial);
        // LÖVE can stay alive on its error screen. A live PID alone is insufficient.
        std::thread::sleep(Duration::from_secs(2));
        let logs = remap(&self.logs(&pid)?, out);
        if failed(&logs) || self.pid(id).as_deref().ok() != Some(pid.as_str()) {
            return Err(CliError::usage(format!(
                "{id} failed during startup\n{logs}"
            )));
        }
        if options.logs {
            message.push('\n');
            message.push_str(&logs);
        }
        if let Some(path) = &options.screenshot {
            let png = checked(self.command().args(["exec-out", "screencap", "-p"]))?;
            if !png.starts_with(b"\x89PNG\r\n\x1a\n") {
                return Err(CliError::usage("ADB did not return a PNG"));
            }
            File::create_new(path)
                .and_then(|mut f| f.write_all(&png))
                .map_err(io)?;
            message.push_str(&format!("\nscreenshot {}", path.display()));
        }
        Ok(message)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn select_only_an_authorized_device() {
        let one =
            "List of devices attached\nusb\toffline\nemulator-5554\tdevice\nother\tunauthorized\n";
        assert_eq!(choose(one, None).unwrap(), "emulator-5554");
        assert!(choose(one, Some("usb")).is_err());
        let two = format!("{one}phone:5555\tdevice\n");
        assert!(choose(&two, None).is_err());
        assert_eq!(choose(&two, Some("phone:5555")).unwrap(), "phone:5555");
        assert!(choose("", None).is_err());
    }
    #[test]
    fn logs_use_exact_package_and_detect_love_error_screen() {
        let list = "package:io.tua.demo2 uid:10333\npackage:io.tua.demo uid:10234\n";
        assert_eq!(package_uid(list, "io.tua.demo"), Some(10234));
        assert_eq!(package_uid(list, "io.tua.dem"), None);
        assert!(failed("I SDL/APP : [LOVE] Error: conf.lua:5: nil"));
        assert!(!failed(
            "I SDL/APP : pixel format wanted SDL_PIXELFORMAT_RGBA8888"
        ));
    }
    #[test]
    fn identifiers_cross_a_remote_shell_boundary() {
        assert!(apk::valid_id("io.tua.moon_run2"));
        for value in [
            "x",
            "x.0",
            "x..y",
            "foo.bar;id",
            "../x",
            "x.y\n",
            "x.y/z",
            "io.tua.*",
        ] {
            assert!(!apk::valid_id(value));
        }
    }
}
