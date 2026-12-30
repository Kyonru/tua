mod support;

use std::fs;
use std::process::Command;

use support::{tua, TempDir};
use tua_core::{CONFIG_FILE, DEFAULT_CONFIG_TEXT};

#[test]
fn game_scale_fixture_checks_builds_and_runs_without_steady_update_garbage() {
    let temp = TempDir::new("gameplay-regression");
    fs::write(
        temp.path().join(CONFIG_FILE),
        format!("language = \"luau\"\n{DEFAULT_CONFIG_TEXT}"),
    )
    .expect("failed to write config");
    fs::create_dir_all(temp.path().join("src")).expect("failed to create source directory");
    fs::write(
        temp.path().join("src/main.tua"),
        include_str!("fixtures/gameplay_regression.tua"),
    )
    .expect("failed to write gameplay fixture");

    let check = tua()
        .arg("check")
        .current_dir(temp.path())
        .output()
        .expect("failed to run tua check");
    assert!(
        check.status.success(),
        "stdout:\n{}\nstderr:\n{}",
        String::from_utf8_lossy(&check.stdout),
        String::from_utf8_lossy(&check.stderr)
    );

    let build = tua()
        .arg("build")
        .current_dir(temp.path())
        .output()
        .expect("failed to run tua build");
    assert!(
        build.status.success(),
        "stdout:\n{}\nstderr:\n{}",
        String::from_utf8_lossy(&build.stdout),
        String::from_utf8_lossy(&build.stderr)
    );
    assert!(temp.path().join("build/tuaobjectpool.lua").is_file());

    let Some(lua) = support::lua_executable() else {
        eprintln!("skipping gameplay runtime validation; no Lua executable was found");
        return;
    };
    let runtime = Command::new(lua)
        .arg("main.lua")
        .current_dir(temp.path().join("build"))
        .output()
        .expect("failed to run emitted gameplay fixture");

    assert!(
        runtime.status.success(),
        "stdout:\n{}\nstderr:\n{}",
        String::from_utf8_lossy(&runtime.stdout),
        String::from_utf8_lossy(&runtime.stderr)
    );
    assert_eq!(
        String::from_utf8_lossy(&runtime.stdout).trim(),
        "gameplay regression passed"
    );
}

#[test]
fn polymorphism_example_checks_and_dispatches_across_modules() {
    let temp = TempDir::new("polymorphism-example");
    fs::write(
        temp.path().join(CONFIG_FILE),
        format!("language = \"luau\"\n{DEFAULT_CONFIG_TEXT}"),
    )
    .unwrap();
    fs::create_dir_all(temp.path().join("src/polymorphism")).unwrap();
    for (path, source) in [
        (
            "src/main.tua",
            include_str!("../../../examples/features/src/polymorphism.tua"),
        ),
        (
            "src/polymorphism/actors.tua",
            include_str!("../../../examples/features/src/polymorphism/actors.tua"),
        ),
    ] {
        fs::write(temp.path().join(path), source).unwrap();
    }
    for operation in ["check", "build"] {
        let output = tua()
            .arg(operation)
            .current_dir(temp.path())
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "{operation}:\n{}\n{}",
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
    }
    let Some(lua) = support::lua_executable() else {
        eprintln!("skipping polymorphism runtime validation; no Lua executable was found");
        return;
    };
    let output = Command::new(lua)
        .arg("main.lua")
        .current_dir(temp.path().join("build"))
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
}

#[test]
fn constructor_method_and_function_defaults_check_build_and_run() {
    let temp = TempDir::new("default-arguments");
    fs::write(
        temp.path().join(CONFIG_FILE),
        format!("language = \"luau\"\n{DEFAULT_CONFIG_TEXT}"),
    )
    .unwrap();
    fs::create_dir_all(temp.path().join("src")).unwrap();
    fs::write(
        temp.path().join("src/main.tua"),
        r#"local Example = {}
Example.__index = Example

function Example.new(value: number?)
  return setmetatable({ value = if value == nil then 3 else value }, Example)
end

type ExampleInstance = typeof(Example.new())

function Example:run(first: boolean?): boolean
  return if first == nil then false else first
end

function Example.call(self: ExampleInstance): boolean
  return self:run()
end

local function after(value: number?): number
  return if value == nil then 7 else value
end

local example = Example.new()
assert(example.value == 3)
assert(example:run() == false)
assert(example:run(true) == true)
assert(example:call() == false)
assert(after() == 7)
assert(after(0) == 0)
"#,
    )
    .unwrap();
    for operation in ["check", "build"] {
        let output = tua()
            .arg(operation)
            .current_dir(temp.path())
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "{}\n{}",
            String::from_utf8_lossy(&output.stdout),
            String::from_utf8_lossy(&output.stderr)
        );
    }
    let Some(lua) = support::lua_executable() else {
        return;
    };
    let output = Command::new(lua)
        .arg("main.lua")
        .current_dir(temp.path().join("build"))
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
}

#[test]
fn touch_gestures_are_optional_and_drive_emitted_named_actions() {
    let temp = TempDir::new("touch-actions");
    fs::write(
        temp.path().join(CONFIG_FILE),
        "language = \"luau\"\nsource = \"src\"\nout = \"build\"\ntarget = \"love11-luajit\"\n",
    )
    .unwrap();
    fs::create_dir(temp.path().join("src")).unwrap();
    let main = temp.path().join("src/main.tua");
    let build = temp.path().join("build");
    let compile = |source: &str| {
        fs::write(&main, source).unwrap();
        let output = tua()
            .arg("build")
            .current_dir(temp.path())
            .output()
            .unwrap();
        assert!(output.status.success(), "{output:?}");
    };
    compile(r#"return input({ controls = { cast = { "key:space" } } })"#);
    assert!(build.join("baton.lua").exists());
    assert!(!build.join("tuatouch.lua").exists());

    compile(include_str!("../../../examples/features/src/input.tua"));
    assert!(build.join("tuatouch.lua").exists());
    if let Some(lua) = support::lua_executable() {
        let output = Command::new(lua)
            .arg("-e")
            .arg(
                r#"
local function up()
  return false
end
love = {
  graphics = { getDimensions = function() return 1280, 720 end },
  keyboard = { isDown = up },
  mouse = { isDown = up },
  timer = { getTime = function() return 0 end },
}
local example = require("main")
assert(example.thrown and example.nextItem)
assert(example.gestures[1].kind == "press")
assert(example.gestures[#example.gestures].kind == "release")
"#,
            )
            .current_dir(&build)
            .output()
            .unwrap();
        assert!(output.status.success(), "{output:?}");
    }
}
