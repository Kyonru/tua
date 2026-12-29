use std::path::Path;

use crate::error::CliError;
use tua_core::{LoadedConfig, ProjectWorkspace};

mod luau;

pub(crate) fn check_standalone(
    cwd: &Path,
    path: &Path,
    deny_warnings: bool,
) -> Result<String, CliError> {
    let path = tua_core::normalize_path(cwd.join(path));
    if let Some(root) = tua_core::config::nearest_config_root(&path) {
        return Err(CliError::usage(format!(
            "run `tua check` from the configured project root {}",
            root.display()
        )));
    }
    if !tua_core::config::is_loose_luau(&path) {
        return Err(CliError::usage("select a standalone .tua or .luau path"));
    }
    luau::check_standalone(&path, deny_warnings)
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub(crate) enum ProjectDiagnosticMode {
    Check,
    Android,
    Lint,
}

pub(crate) fn run_check(
    cwd: impl AsRef<Path>,
    mut loaded: LoadedConfig,
    deny_warnings: bool,
    love: Option<&Path>,
    android: bool,
) -> Result<String, CliError> {
    let mode = if android {
        use tua_core::{config::ShaderValidationMode, shader_validation::ShaderTarget};
        let shaders = &mut loaded.config.shaders;
        if shaders.validate == ShaderValidationMode::Off {
            shaders.validate = ShaderValidationMode::Auto;
        }
        if !shaders.targets.contains(&ShaderTarget::Gles) {
            shaders.targets.push(ShaderTarget::Gles);
        }
        ProjectDiagnosticMode::Android
    } else {
        ProjectDiagnosticMode::Check
    };
    run_retained_project_diagnostics(cwd.as_ref(), loaded, mode, deny_warnings, false, love)
}

pub(crate) fn run_retained_project_diagnostics(
    cwd: &Path,
    loaded: LoadedConfig,
    mode: ProjectDiagnosticMode,
    deny_warnings: bool,
    strict_lint: bool,
    love: Option<&Path>,
) -> Result<String, CliError> {
    let workspace = ProjectWorkspace::from_loaded(cwd, loaded);
    luau::run_luau_check(&workspace, mode, deny_warnings, strict_lint, love)
}
