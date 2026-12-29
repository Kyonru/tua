//! Local debug packaging. Reuse the official Android player's bytecode and
//! native libraries, with our own manifest, resource table and game asset.
use super::{checked, io, sdk};
use crate::{atomic_fs, package::xml_escape, CliError};
use sha2::{Digest, Sha256};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

// GameActivity reads R.bool.embed by its compiled resource ID. Only extract
// from this known player, never an arbitrary ZIP or another resource layout.
const PLAYER_SHA256: &str = "10a804f84da2cbe1b9c65736bcae0572accc1c7ded46b132c2de73d7e35b1f00";
const PLAYER: &str = "love-11.5-android.apk";
const MANIFEST: &str = include_str!("AndroidManifest.xml");

pub(super) fn valid_id(id: &str) -> bool {
    id.len() <= 200
        && id.contains('.')
        && id.split('.').all(|s| {
            s.starts_with(|c: char| c.is_ascii_alphabetic())
                && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')
        })
}

fn latest(dir: &Path, prefix: &str, tool: &str) -> Result<PathBuf, CliError> {
    fs::read_dir(dir)
        .map_err(|e| CliError::usage(format!("Android SDK {}: {e}", dir.display())))?
        .flatten()
        .filter_map(|e| {
            let version = e
                .file_name()
                .to_str()?
                .strip_prefix(prefix)?
                .split('.')
                .map(str::parse::<u32>)
                .collect::<Result<Vec<_>, _>>()
                .ok()?;
            e.path().join(tool).is_file().then_some((version, e.path()))
        })
        .max()
        .map(|(_, path)| path)
        .ok_or_else(|| {
            CliError::usage(format!(
                "install Android SDK {tool} under {}",
                dir.display()
            ))
        })
}

fn jdk(tool: &str) -> Command {
    let path = env::var_os("JAVA_HOME").map(|home| PathBuf::from(home).join("bin").join(tool));
    Command::new(path.unwrap_or_else(|| tool.into()))
}

fn debug_key(home: &Path) -> Result<PathBuf, CliError> {
    let key = home.join("debug.keystore");
    if !key.is_file() {
        fs::create_dir_all(home).map_err(io)?;
        let stage = tempfile::tempdir_in(home).map_err(io)?;
        let temp = stage.path().join("key");
        checked(
            jdk("keytool")
                .arg("-genkeypair")
                .arg("-keystore")
                .arg(&temp)
                .args([
                    "-storepass",
                    "android",
                    "-keypass",
                    "android",
                    "-keyalg",
                    "RSA",
                    "-keysize",
                    "2048",
                    "-alias",
                    "androiddebugkey",
                    "-validity",
                    "10000",
                    "-dname",
                    "CN=Tua Debug",
                ]),
        )?;
        // Two concurrent first builds must never rotate one another's key.
        if let Err(error) = fs::hard_link(temp, &key) {
            if error.kind() != std::io::ErrorKind::AlreadyExists {
                return Err(io(error));
            }
        }
    }
    Ok(key)
}

pub(crate) fn build_apk(
    archive: &[u8],
    name: &str,
    id: &str,
    runtime: Option<&Path>,
    output: &Path,
) -> Result<(), CliError> {
    if !valid_id(id) {
        return Err(CliError::usage(
            "invalid Android application identifier (example: io.tua.moonrun)",
        ));
    }
    let home = env::home_dir()
        .ok_or_else(|| CliError::usage("cannot find Android debug key home"))?
        .join(".tua/android");
    let player = runtime
        .map(Path::to_owned)
        .or_else(|| env::var_os("TUA_ANDROID_LOVE").map(PathBuf::from))
        .unwrap_or_else(|| home.join(PLAYER));
    let bytes = fs::read(&player).map_err(|e| {
        let path = player.display();
        CliError::usage(format!(
            "cannot read {path}: {e}. Supply --love PATH to the official \
             https://github.com/love2d/love/releases/download/11.5/{PLAYER}"
        ))
    })?;
    if format!("{:x}", Sha256::digest(&bytes)) != PLAYER_SHA256 {
        return Err(CliError::usage(format!(
            "expected the official {PLAYER} (SHA-256 {PLAYER_SHA256})"
        )));
    }
    let sdk = sdk()?;
    let tools = latest(
        &sdk.join("build-tools"),
        "",
        if cfg!(windows) { "aapt2.exe" } else { "aapt2" },
    )?;
    let platform = latest(&sdk.join("platforms"), "android-", "android.jar")?;
    let stage = tempfile::tempdir().map_err(io)?;
    let dir = stage.path();
    fs::write(dir.join("player.apk"), bytes).map_err(io)?;
    fs::create_dir_all(dir.join("res/values")).map_err(io)?;
    fs::create_dir(dir.join("assets")).map_err(io)?;
    fs::write(dir.join("assets/game.love"), archive).map_err(io)?;
    fs::write(
        dir.join("AndroidManifest.xml"),
        MANIFEST
            .replace("{id}", id)
            .replace("{name}", &xml_escape(name)),
    )
    .map_err(io)?;
    fs::write(
        dir.join("res/values/bools.xml"),
        r#"<resources><bool name="embed">true</bool></resources>"#,
    )
    .map_err(io)?;
    fs::write(dir.join("ids"), format!("{id}:bool/embed = 0x7f040002\n")).map_err(io)?;
    let tool = |name: &str| {
        let mut command = Command::new(tools.join(name));
        command.current_dir(dir);
        command
    };
    checked(tool("aapt2").args(["compile", "--dir", "res", "-o", "res.zip"]))?;
    checked(
        tool("aapt2")
            .args([
                "link",
                "-o",
                "base.apk",
                "--manifest",
                "AndroidManifest.xml",
                "--stable-ids",
                "ids",
                "-I",
            ])
            .arg(platform.join("android.jar"))
            .arg("res.zip"),
    )?;
    checked(
        jdk("jar")
            .current_dir(dir)
            .args(["xf", "player.apk", "classes.dex", "lib"]),
    )?;
    checked(
        jdk("jar")
            .current_dir(dir)
            .args(["uf0", "base.apk", "classes.dex", "lib", "assets"]),
    )?;
    checked(tool("zipalign").args(["4", "base.apk", "aligned.apk"]))?;
    let signer = if cfg!(windows) {
        "apksigner.bat"
    } else {
        "apksigner"
    };
    checked(
        tool(signer)
            .args(["sign", "--ks"])
            .arg(debug_key(&home)?)
            .args([
                "--ks-pass",
                "pass:android",
                "--out",
                "signed.apk",
                "aligned.apk",
            ]),
    )?;
    checked(tool(signer).args(["verify", "signed.apk"]))?;
    atomic_fs::copy(&dir.join("signed.apk"), output).map_err(io)
}
