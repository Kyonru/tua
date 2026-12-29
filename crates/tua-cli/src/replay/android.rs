//! Package the same isolated LÖVE scenario as desktop. Android activities
//! don't inherit the host environment, so configure only the two wrappers.
use super::{io, ReplayOptions, CONF, RUNTIME};
use crate::{
    android::{build_apk, Device},
    package::replay_archive,
    CliError,
};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    fs,
    path::Path,
    time::{Duration, Instant},
};

fn configure(
    game: &Path,
    options: &ReplayOptions,
    identity: &str,
    id: &str,
    metadata: &mut Value,
) -> Result<(), CliError> {
    // Only internally generated identifiers and numbers enter Lua source.
    let prefix = format!(
        r#"local settings = {{
  TUA_REPLAY_OUTPUT = "/data/data/{id}/files",
  TUA_REPLAY_IDENTITY = "{identity}",
  TUA_REPLAY_SCENARIO = "__tua_replay_scenario",
  TUA_REPLAY_FRAMES = "{}",
  TUA_REPLAY_FPS = "{}",
  TUA_REPLAY_SEED = "{}",
  TUA_REPLAY_CHECK_SHADERS = "{}",
  TUA_REPLAY_CAPTURE = "{}",
}}
local os = {{ getenv = function(key) return settings[key] end }}
"#,
        options.frames,
        options.fps,
        options.seed,
        u8::from(options.check_shaders),
        u8::from(options.capture || options.video)
    );
    fs::write(game.join("conf.lua"), format!("{prefix}{CONF}")).map_err(io)?;
    let wrapper = format!("{prefix}{RUNTIME}");
    metadata["runtime_wrapper_sha256"] = json!(format!("{:x}", Sha256::digest(&wrapper)));
    fs::write(game.join("__tua_replay_runtime.lua"), wrapper).map_err(io)
}

// ADB shell -T preserves binary data and the exit status. Only request known
// files from the disposable app, never unpack a device-controlled directory.
fn read(device: &Device, id: &str, name: &str) -> Result<Option<Vec<u8>>, CliError> {
    let data = device
        .command()
        .args(["shell", "-T", "run-as", id, "cat", name])
        .output()
        .map_err(io)?;
    if data.status.success() {
        return Ok(Some(data.stdout));
    }
    let reason = String::from_utf8_lossy(&data.stderr);
    if reason.contains("No such file or directory") {
        return Ok(None);
    }
    Err(CliError::usage(format!(
        "cannot read Android replay {name}: {reason}"
    )))
}

fn collect(
    device: &Device,
    id: &str,
    options: &ReplayOptions,
    output: &Path,
) -> Result<(), CliError> {
    device.text(&["shell", "run-as", id, "mkdir", "-p", "files/frames"])?;
    device.launch(id)?;
    let start = Instant::now();
    let pid = device.pid(id).ok();
    let expected = format!("TUA_REPLAY_OK\t{}", options.frames);
    let mut stopped = false;
    loop {
        let records = read(device, id, "files/runtime.tsv")?.unwrap_or_default();
        let text = String::from_utf8_lossy(&records);
        let success = text.lines().any(|line| line == expected);
        let timeout = start.elapsed() >= Duration::from_secs(options.timeout.into());
        if success || stopped || timeout || text.lines().any(|line| line == "TUA_REPLAY_ERROR") {
            fs::write(output.join("runtime.tsv"), &records).map_err(io)?;
            let mut logs = pid
                .as_ref()
                .and_then(|p| device.logs(p).ok())
                .unwrap_or_default();
            if !logs.contains("TUA_REPLAY_ERROR") {
                if let Some(error) = read(device, id, "files/replay-error.log")? {
                    logs.push('\n');
                    logs.push_str(&String::from_utf8_lossy(&error));
                }
            }
            fs::write(output.join("runtime.log"), logs).map_err(io)?;
            if !success && timeout {
                return Err(CliError::usage(format!(
                    "Android replay timed out after {}s",
                    options.timeout
                )));
            }
            if !success {
                return Err(CliError::usage("Android replay failed before verification"));
            }
            break;
        }
        std::thread::sleep(Duration::from_millis(150));
        // Read once more after exit to catch the final flush of a short replay.
        stopped = device.pid(id).is_err();
        // A configuration error may leave LÖVE on its error screen before
        // the replay can install its handler or write a runtime record.
        if !stopped && !text.contains("TUA_REPLAY_RUNTIME\t") {
            if let Some(pid) = &pid {
                stopped = crate::android::failed(&device.logs(pid)?);
            }
        }
    }
    if options.capture || options.video {
        for frame in 1..=options.frames {
            let path = format!("frames/{frame:06}.png");
            let bytes = read(device, id, &format!("files/{path}"))?
                .filter(|png| png.starts_with(b"\x89PNG\r\n\x1a\n"))
                .ok_or_else(|| {
                    CliError::usage(format!("invalid Android capture at frame {frame}"))
                })?;
            fs::write(output.join(path), bytes).map_err(io)?;
        }
    }
    Ok(())
}

pub(super) fn run(
    options: &ReplayOptions,
    game: &Path,
    output: &Path,
    identity: &str,
    metadata: &mut Value,
) -> Result<(), CliError> {
    let device = Device::select(options.device.as_deref())?;
    let id = format!("io.tua.replay.{}", identity.replace('-', "_"));
    metadata["android_device"] = json!(device.serial);
    metadata["android_package"] = json!(id);
    configure(game, options, identity, &id, metadata)?;
    let stage = tempfile::tempdir().map_err(io)?;
    let apk = stage.path().join("replay.apk");
    build_apk(
        &replay_archive(game)?,
        "Tua Replay",
        &id,
        options.love.as_deref(),
        &apk,
    )?;
    device.install(&apk, false)?;
    let result = collect(&device, &id, options, output);
    if let Err(error) = device.text(&["uninstall", &id]) {
        metadata["cleanup_error"] = json!(error.message);
        if result.is_ok() {
            return Err(CliError::usage(format!(
                "could not uninstall {id}: {}",
                error.message
            )));
        }
    }
    result
}
