//! Local stdio service. Only aggregate measurements are exposed.
use serde_json::{json, Value};
use std::{
    io::{self, BufRead, Read, Write},
    mem::size_of,
};

#[repr(C)]
#[derive(Default)]
struct Memory {
    length: u32,
    load: u32,
    total: u64,
    available: u64,
    rest: [u64; 5],
}
#[link(name = "kernel32")]
extern "system" {
    fn GetTickCount64() -> u64;
    fn GlobalMemoryStatusEx(m: *mut Memory) -> i32;
    fn GetSystemTimes(idle: *mut u64, kernel: *mut u64, user: *mut u64) -> i32;
}
fn times() -> io::Result<(u64, u64)> {
    let (mut idle, mut kernel, mut user) = (0, 0, 0);
    // SAFETY: Windows FILETIME is two consecutive 32-bit words, little endian.
    if unsafe { GetSystemTimes(&mut idle, &mut kernel, &mut user) } == 0 {
        return Err(io::Error::last_os_error());
    }
    Ok((idle, kernel + user))
}
fn snapshot() -> io::Result<Value> {
    let mut mem = Memory {
        length: size_of::<Memory>() as u32,
        ..Default::default()
    };
    let (idle, total) = times()?;
    std::thread::sleep(std::time::Duration::from_millis(300));
    let (idle2, total2) = times()?;
    // SAFETY: repr(C) MEMORYSTATUSEX is initialized with the required length.
    if unsafe { GlobalMemoryStatusEx(&mut mem) } == 0 {
        return Err(io::Error::last_os_error());
    }
    let elapsed = total2.saturating_sub(total);
    if elapsed == 0 {
        return Err(io::Error::other("CPU sample unavailable"));
    }
    let used = elapsed.saturating_sub(idle2.saturating_sub(idle));
    let uptime = unsafe { GetTickCount64() } / 1000;
    Ok(
        json!({"cpuPercent":(used*1000/elapsed) as f64/10.0,"availableBytes":mem.available,"totalBytes":mem.total,"uptimeSeconds":uptime}),
    )
}

#[derive(Default)]
struct Session {
    negotiated: bool,
    ready: bool,
}
impl Session {
    fn dispatch(&mut self, q: Value) -> Option<Value> {
        let id = &q["id"];
        let error = |code: i32, message: &str| {
            Some(json!({"jsonrpc":"2.0","id":id,"error":{"code":code,"message":message}}))
        };
        if q["jsonrpc"] != "2.0" || !q["method"].is_string() {
            return error(-32600, "Invalid Request");
        }
        let method = q["method"].as_str()?;
        if q.get("id").is_none() {
            if method == "notifications/initialized" && self.negotiated {
                self.ready = true;
            }
            return None;
        }
        let result = match method {
            "initialize" => {
                self.negotiated = true;
                self.ready = false;
                let version = match q["params"]["protocolVersion"].as_str() {
                    Some(v @ ("2024-11-05" | "2025-03-26" | "2025-06-18")) => v,
                    _ => "2025-11-25",
                };
                json!({"protocolVersion":version,"capabilities":{"tools":{}},"serverInfo":{"name":"jebtool","version":env!("CARGO_PKG_VERSION")}})
            }
            "ping" => json!({}),
            _ if !self.ready => return error(-32002, "Not initialized"),
            "tools/list" => {
                json!({"tools":[{"name":"system_status","description":"Đo CPU, RAM và thời gian hoạt động của máy này.","inputSchema":{"type":"object","properties":{},"additionalProperties":false},"annotations":{"readOnlyHint":true}}]})
            }
            "tools/call" => {
                if q["params"]["name"] != "system_status"
                    || q["params"]
                        .get("arguments")
                        .is_some_and(|a| a != &json!({}))
                {
                    return error(-32602, "Unknown tool or invalid arguments");
                }
                match snapshot() {
                    Ok(data) => json!({"content":[{"type":"text","text":data.to_string()}]}),
                    Err(e) => {
                        json!({"isError":true,"content":[{"type":"text","text":e.to_string()}]})
                    }
                }
            }
            _ => return error(-32601, "Method not found"),
        };
        Some(json!({"jsonrpc":"2.0","id":id,"result":result}))
    }
}
pub fn serve() -> io::Result<()> {
    let mut input = io::stdin().lock();
    let mut output = io::stdout().lock();
    let mut session = Session::default();
    loop {
        let mut line = String::new();
        let size = input.by_ref().take(1_048_577).read_line(&mut line)?;
        if size == 0 {
            return Ok(());
        }
        if size > 1_048_576 {
            return Err(io::Error::other("Message too large"));
        }
        let reply = match serde_json::from_str(&line) {
            Ok(q) => session.dispatch(q),
            Err(_) => Some(
                json!({"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"Parse error"}}),
            ),
        };
        if let Some(r) = reply {
            writeln!(output, "{r}")?;
            output.flush()?;
        }
    }
}
#[test]
fn session_flow() {
    let mut s = Session::default();
    let call = |id, method| json!({"jsonrpc":"2.0","id":id,"method":method});
    assert!(s.dispatch(call(0, "tools/list")).unwrap()["error"].is_object());
    assert!(
        s.dispatch(call(1, "initialize")).unwrap()["result"]["capabilities"]["tools"].is_object()
    );
    assert!(s
        .dispatch(json!({"jsonrpc":"2.0","method":"notifications/initialized"}))
        .is_none());
    assert_eq!(
        s.dispatch(call(2, "tools/list")).unwrap()["result"]["tools"][0]["name"],
        "system_status"
    );
    assert!(s.dispatch(call(3, "tools/call")).unwrap()["error"].is_object());
    assert!(snapshot().unwrap()["totalBytes"].as_u64().unwrap() > 0);
}
