#![windows_subsystem = "windows"]
mod mcp;
use std::{
    env,
    fs::{self, OpenOptions},
    io::{self, Write},
    os::windows::{fs::OpenOptionsExt, process::CommandExt},
    path::PathBuf,
    process::Command,
};
const SCRIPT: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/Jebtool.ps1"));

#[link(name = "user32")]
extern "system" {
    fn MessageBoxW(hwnd: usize, text: *const u16, title: *const u16, kind: u32) -> i32;
}

fn desktop() -> io::Result<()> {
    let exe = env::current_exe()?;
    let home = PathBuf::from(
        env::var_os("LOCALAPPDATA").ok_or_else(|| io::Error::other("Missing LOCALAPPDATA"))?,
    )
    .join("Jebtool")
    .join("Runtime");
    fs::create_dir_all(&home)?;
    let path = home.join(format!(
        "Jebtool-{}-{}.ps1",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos()
    ));
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .share_mode(0)
        .open(&path)?;
    file.write_all(SCRIPT)?;
    drop(file);
    let result = (|| {
        let mut lock = OpenOptions::new().read(true).share_mode(1).open(&path)?;
        let mut data = Vec::new();
        io::Read::read_to_end(&mut lock, &mut data)?;
        if data != SCRIPT {
            return Err(io::Error::other("Script changed"));
        }
        drop(data);
        let shell = PathBuf::from(
            env::var_os("SystemRoot").ok_or_else(|| io::Error::other("Missing SystemRoot"))?,
        )
        .join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
        // WinForms owns the visible UI. Do not allocate a second console.
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        let status = Command::new(shell)
            .creation_flags(CREATE_NO_WINDOW)
            .args(["-NoLogo", "-NoProfile", "-STA", "-File"])
            .arg(&path)
            .arg("-JebDesktop")
            .arg(&exe)
            .current_dir(exe.parent().unwrap())
            .status()?;
        if !status.success() {
            return Err(io::Error::other(format!("Windows PowerShell ({status}). Kiểm tra chính sách chạy script hoặc nhật ký Windows.")));
        }
        Ok(())
    })();
    let _ = fs::remove_file(path);
    result
}
fn main() {
    if env::args_os().nth(1).is_some_and(|a| a == "--mcp-server") {
        if mcp::serve().is_err() {
            std::process::exit(1);
        }
    } else if let Err(e) = desktop() {
        let text: Vec<_> = format!("Không thể chạy Jebtool.\n{e}\0")
            .encode_utf16()
            .collect();
        let title: Vec<_> = "Jebtool\0".encode_utf16().collect();
        // SAFETY: both UTF-16 buffers live until the modal dialog returns.
        unsafe {
            MessageBoxW(0, text.as_ptr(), title.as_ptr(), 16);
        }
        std::process::exit(1)
    }
}
