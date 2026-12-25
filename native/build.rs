use std::{env, fs, path::PathBuf, process::Command};

fn main() {
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    println!("cargo:rerun-if-changed=../Jebtool.ps1");
    println!("cargo:rerun-if-changed=../Jebtool.ico");
    println!("cargo:rerun-if-changed=app.rc");
    let source = fs::read_to_string("../Jebtool.ps1").unwrap();
    let mut script = String::from("\u{feff}");
    for line in source.trim_start_matches('\u{feff}').lines() {
        if let Some(name) = line
            .trim()
            .strip_prefix(". \"$PSScriptRoot/modules/")
            .and_then(|s| s.strip_suffix('"'))
        {
            assert!(!name.contains(['/', '\\']) && name.ends_with(".ps1"));
            let path = format!("../modules/{name}");
            println!("cargo:rerun-if-changed={path}");
            script.push_str(
                fs::read_to_string(path)
                    .unwrap()
                    .trim_start_matches('\u{feff}'),
            );
        } else {
            script.push_str(line);
        }
        script.push('\n');
    }
    println!("cargo:rerun-if-changed=../modules/topics.json");
    let policy = fs::read_to_string("../modules/topics.json").unwrap();
    assert!(!policy.contains('\''));
    let script = script.replace(
        r#"Get-Content -Raw -Encoding UTF8 -LiteralPath "$PSScriptRoot/topics.json" | ConvertFrom-Json"#,
        &format!("'{policy}' | ConvertFrom-Json"),
    );
    fs::write(out.join("Jebtool.ps1"), script).unwrap();
    let res = out.join("app.res");
    let status = Command::new("rc.exe")
        .arg("/nologo")
        .arg("/fo")
        .arg(&res)
        .arg("app.rc")
        .status()
        .expect("Windows SDK rc.exe");
    assert!(status.success());
    println!("cargo:rustc-link-arg={}", res.display());
}
