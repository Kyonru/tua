//! Update one installed KNULLI port without modifying its launcher or saves.
use super::{CliError, Digest, PackageOptions, PackageTarget, Sha256};
use std::io::Write;
use std::process::{Command, Stdio};

pub(super) struct Device<'a> {
    serial: &'a str,
    destination: String,
}

fn component(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 128
        && value.as_bytes()[0].is_ascii_alphanumeric()
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b))
}

impl<'a> Device<'a> {
    pub(super) fn from_options(options: &'a PackageOptions) -> Result<Option<Self>, CliError> {
        if options.adb.is_none() && options.port.is_none() {
            return Ok(None);
        }
        let (Some(serial), Some(port), Some(name)) = (&options.adb, &options.port, &options.name)
        else {
            return Err(CliError::usage(
                "deploy with --adb SERIAL --port FOLDER --name NAME",
            ));
        };
        if options.target != PackageTarget::Love || options.list_targets {
            return Err(CliError::usage("--adb requires the love package target"));
        }
        // The two components cross a remote shell boundary. Never interpolate
        // the project path, a sanitized fallback name, or the device serial.
        if !component(port) || !component(name) || name.ends_with('.') {
            return Err(CliError::usage("use a simple port folder and package name with letters, digits, dots, underscores or dashes"));
        }
        if serial.is_empty() || serial.starts_with('-') || serial.contains(char::is_whitespace) {
            return Err(CliError::usage("expected an explicit ADB device serial"));
        }
        Ok(Some(Self {
            serial,
            destination: format!("/userdata/roms/ports/{port}/{name}.love"),
        }))
    }

    fn shell(&self) -> Command {
        let mut adb = Command::new("adb");
        adb.args(["-s", self.serial, "shell", "-T"]);
        adb
    }

    pub(super) fn update(&self, archive: &[u8]) -> Result<String, CliError> {
        let path = &self.destination;
        let hash = format!("{:x}", Sha256::digest(archive));
        let (folder, _) = path.rsplit_once('/').expect("absolute port path");
        let check =
            format!("test ! -L {folder} && test -f {path} && test ! -L {path} && sha256sum {path}");
        let result = self.shell().arg(check).output().map_err(adb_error)?;
        if !result.status.success() {
            return Err(CliError::usage(format!(
                "cannot verify installed port {path} on {}: {}",
                self.serial,
                String::from_utf8_lossy(&result.stderr).trim()
            )));
        }
        let output = String::from_utf8_lossy(&result.stdout);
        let old = output
            .split_whitespace()
            .next()
            .filter(|s| s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit()))
            .ok_or_else(|| CliError::usage("invalid device sha256sum result"))?;
        if old == hash {
            return Ok(format!("already installed on {} at {path}", self.serial));
        }
        let script = publish_script(path, old, &hash);
        let mut child = self
            .shell()
            .arg(script)
            .stdin(Stdio::piped())
            .spawn()
            .map_err(adb_error)?;
        let sent = child.stdin.take().expect("piped stdin").write_all(archive);
        let status = child.wait().map_err(adb_error)?;
        sent.map_err(adb_error)?;
        if !status.success() {
            return Err(CliError::usage(format!(
                "ADB update failed for {path} on {}",
                self.serial
            )));
        }
        Ok(format!(
            "updated {path} on {} for the next launch",
            self.serial
        ))
    }
}

fn adb_error(error: std::io::Error) -> CliError {
    CliError::usage(format!("cannot update KNULLI port with adb: {error}"))
}

// A failed transfer or a concurrent change must not replace the installed game.
fn publish_script(path: &str, old: &str, new: &str) -> String {
    format!(
        r#"set -e
target={path}
test ! -L "${{target%/*}}"
tmp=$(mktemp "$target.XXXXXX")
trap 'rm -f "$tmp"' EXIT
cat > "$tmp"
test "$(sha256sum "$tmp")" = "{new}  $tmp"
test ! -L "$target" && test -f "$target" || exit 1
test "$(sha256sum "$target")" = "{old}  $target"
mv -f "$tmp" "$target""#
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(unix)]
    #[test]
    fn publish_checks_both_versions_and_removes_staging_file() {
        use std::fs;
        let scratch =
            crate::atomic_fs::DirectoryStage::new(&std::env::temp_dir().join("tua-port")).unwrap();
        let target = scratch.path().join("game.love");
        fs::write(&target, "old").unwrap();
        let digest = |data: &str| format!("{:x}", Sha256::digest(data.as_bytes()));
        for (previous, incoming, ok) in [
            ("old", "partial", false),
            ("changed", "new", false),
            ("old", "new", true),
        ] {
            let script = publish_script("game.love", &digest(previous), &digest("new"));
            let mut shell = Command::new("sh")
                .current_dir(scratch.path())
                .args(["-c", &format!("sha256sum() {{ if command -v shasum >/dev/null; then shasum -a 256 \"$@\"; else command sha256sum \"$@\"; fi; }}\n{script}")])
                .stdin(Stdio::piped()).spawn().unwrap();
            shell
                .stdin
                .take()
                .unwrap()
                .write_all(incoming.as_bytes())
                .unwrap();
            assert_eq!(shell.wait().unwrap().success(), ok);
            assert_eq!(
                fs::read_to_string(&target).unwrap(),
                if ok { "new" } else { "old" }
            );
            assert_eq!(fs::read_dir(scratch.path()).unwrap().count(), 1);
        }
    }

    #[test]
    fn only_explicit_ports_cross_the_shell_boundary() {
        let mut options = PackageOptions {
            name: Some("Moon-Run".into()),
            adb: Some("0123".into()),
            port: Some("moon-run".into()),
            ..Default::default()
        };
        let device = Device::from_options(&options).unwrap().unwrap();
        assert_eq!(
            device.destination,
            "/userdata/roms/ports/moon-run/Moon-Run.love"
        );
        for name in [
            "", ".", "..", "../game", "x;id", "x$(echo)", "-x", "x/y", "x\ny",
        ] {
            options.port = Some(name.into());
            assert!(Device::from_options(&options).is_err());
        }
        options.port = Some("game".into());
        options.name = None;
        assert!(Device::from_options(&options).is_err());
    }
}
