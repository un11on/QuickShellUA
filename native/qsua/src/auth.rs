//! Safe, zero-build-dep PAM authentication helper (`qsua auth [--service <name>]`).
//!
//! Security properties:
//! - Password is read ONLY from stdin (never from argv / environment).
//! - Password buffer is explicitly zeroed via `ptr::write_volatile` after verification.
//! - Loads `libpam.so.0` (fallback `libpam.so`) dynamically at runtime via `dlopen`/`dlsym`,
//!   so no `libpam-dev` / `bindgen` is needed at compile time.
//! - Resolves the current user dynamically via `getpwuid(getuid())`.

use std::ffi::{CStr, CString};
use std::io::{self, BufRead};
use std::os::raw::{c_char, c_int, c_void};
use std::ptr;
use std::sync::atomic::{compiler_fence, Ordering};

const PAM_SUCCESS: c_int = 0;
const PAM_PROMPT_ECHO_OFF: c_int = 1;
const PAM_CONV_ERR: c_int = 19;

#[repr(C)]
struct PamMessage {
    msg_style: c_int,
    msg: *const c_char,
}

#[repr(C)]
struct PamResponse {
    resp: *mut c_char,
    resp_retcode: c_int,
}

type PamConvFn = unsafe extern "C" fn(
    num_msg: c_int,
    msg: *mut *const PamMessage,
    resp: *mut *mut PamResponse,
    appdata_ptr: *mut c_void,
) -> c_int;

#[repr(C)]
struct PamConv {
    conv: Option<PamConvFn>,
    appdata_ptr: *mut c_void,
}

type PamStartFn = unsafe extern "C" fn(
    service_name: *const c_char,
    user: *const c_char,
    pam_conversation: *const PamConv,
    pamh: *mut *mut c_void,
) -> c_int;

type PamAuthenticateFn = unsafe extern "C" fn(pamh: *mut c_void, flags: c_int) -> c_int;
type PamEndFn = unsafe extern "C" fn(pamh: *mut c_void, pam_status: c_int) -> c_int;
type PamStrerrorFn = unsafe extern "C" fn(pamh: *mut c_void, errnum: c_int) -> *const c_char;

struct DlHandle(*mut c_void);

impl Drop for DlHandle {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe {
                libc::dlclose(self.0);
            }
        }
    }
}

fn zeroize_bytes(buf: &mut [u8]) {
    for b in buf.iter_mut() {
        unsafe {
            ptr::write_volatile(b, 0);
        }
    }
    compiler_fence(Ordering::SeqCst);
}

unsafe extern "C" fn pam_conv_callback(
    num_msg: c_int,
    msg: *mut *const PamMessage,
    resp: *mut *mut PamResponse,
    appdata_ptr: *mut c_void,
) -> c_int {
    if num_msg <= 0 || msg.is_null() || resp.is_null() || appdata_ptr.is_null() {
        return PAM_CONV_ERR;
    }

    let count = num_msg as usize;
    let responses =
        libc::calloc(count, std::mem::size_of::<PamResponse>()) as *mut PamResponse;
    if responses.is_null() {
        return PAM_CONV_ERR;
    }

    let pw_ptr = appdata_ptr as *const c_char;

    for i in 0..count {
        let m = *msg.add(i);
        if m.is_null() {
            continue;
        }
        if (*m).msg_style == PAM_PROMPT_ECHO_OFF {
            let dup = libc::strdup(pw_ptr);
            if dup.is_null() {
                for j in 0..i {
                    let prev = (*responses.add(j)).resp;
                    if !prev.is_null() {
                        libc::free(prev as *mut c_void);
                    }
                }
                libc::free(responses as *mut c_void);
                return PAM_CONV_ERR;
            }
            (*responses.add(i)).resp = dup;
            (*responses.add(i)).resp_retcode = 0;
        }
    }

    *resp = responses;
    PAM_SUCCESS
}

fn current_username() -> Result<String, String> {
    unsafe {
        let uid = libc::getuid();
        let pw = libc::getpwuid(uid);
        if pw.is_null() || (*pw).pw_name.is_null() {
            return Err(format!("could not resolve username for uid {uid}"));
        }
        CStr::from_ptr((*pw).pw_name)
            .to_str()
            .map(|s| s.to_string())
            .map_err(|_| "non-UTF8 username".to_string())
    }
}

fn open_libpam() -> Result<DlHandle, String> {
    for lib_name in [b"libpam.so.0\0".as_slice(), b"libpam.so\0".as_slice()] {
        let handle = unsafe {
            libc::dlopen(
                lib_name.as_ptr() as *const c_char,
                libc::RTLD_NOW | libc::RTLD_LOCAL,
            )
        };
        if !handle.is_null() {
            return Ok(DlHandle(handle));
        }
    }
    Err("failed to load libpam.so.0 (or libpam.so)".to_string())
}

unsafe fn load_sym<T>(handle: *mut c_void, name: &[u8]) -> Result<T, String> {
    let ptr = libc::dlsym(handle, name.as_ptr() as *const c_char);
    if ptr.is_null() {
        let s = CStr::from_bytes_with_nul(name)
            .map(|c| c.to_string_lossy().into_owned())
            .unwrap_or_else(|_| "unknown".into());
        return Err(format!("missing PAM symbol: {s}"));
    }
    Ok(std::mem::transmute_copy(&ptr))
}

fn read_password_from_stdin() -> Result<Vec<u8>, String> {
    let stdin = io::stdin();
    let mut handle = stdin.lock();
    let mut raw = Vec::with_capacity(64);
    handle
        .read_until(b'\n', &mut raw)
        .map_err(|e| format!("failed to read password from stdin: {e}"))?;

    while matches!(raw.last(), Some(b'\n' | b'\r')) {
        raw.pop();
    }
    // Ensure NUL-terminated C buffer without embedded NUL bytes.
    raw.retain(|&b| b != 0);
    raw.push(0);
    Ok(raw)
}

fn emit_result(ok: bool, error: Option<&str>) -> i32 {
    if ok {
        println!("{{\"ok\":true}}");
        0
    } else {
        let val = serde_json::json!({
            "ok": false,
            "error": error.unwrap_or("authentication failed")
        });
        println!("{val}");
        1
    }
}

fn print_help() {
    println!("qsua auth — verify current user's password via Linux-PAM");
    println!();
    println!("Usage:");
    println!("  printf '%s\\n' \"$PASSWORD\" | qsua auth [--service <name>]");
    println!();
    println!("Options:");
    println!("  --service <name>   PAM service name in /etc/pam.d/ (default: login)");
    println!("  -h, --help         Show this help");
    println!();
    println!("Security:");
    println!("  Reads password strictly from stdin and zeroes it in memory after verification.");
    println!("  Outputs a single JSON line: {{\"ok\":true}} (exit 0) or {{\"ok\":false,\"error\":\"...\"}} (exit 1).");
}

pub fn run(args: &[String]) -> i32 {
    let mut service = String::from("login");
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "-h" | "--help" => {
                print_help();
                return 0;
            }
            "--service" => {
                let Some(val) = args.get(i + 1) else {
                    return emit_result(false, Some("--service requires a value"));
                };
                if val.is_empty() || val.contains('/') || val.contains('\0') {
                    return emit_result(false, Some("invalid PAM service name"));
                }
                service = val.clone();
                i += 2;
            }
            other => {
                return emit_result(
                    false,
                    Some(&format!("unknown option '{other}' (password must be passed via stdin)")),
                );
            }
        }
    }

    let mut pw_buf = match read_password_from_stdin() {
        Ok(b) => b,
        Err(e) => return emit_result(false, Some(&e)),
    };

    let outcome = authenticate_pam(&service, &pw_buf);
    zeroize_bytes(&mut pw_buf);

    match outcome {
        Ok(()) => emit_result(true, None),
        Err(e) => emit_result(false, Some(&e)),
    }
}

fn authenticate_pam(service: &str, pw_cstr_bytes: &[u8]) -> Result<(), String> {
    let username = current_username()?;
    let c_service = CString::new(service).map_err(|_| "invalid service name".to_string())?;
    let c_user = CString::new(username).map_err(|_| "invalid username".to_string())?;

    let lib = open_libpam()?;
    let pam_start: PamStartFn = unsafe { load_sym(lib.0, b"pam_start\0")? };
    let pam_authenticate: PamAuthenticateFn = unsafe { load_sym(lib.0, b"pam_authenticate\0")? };
    let pam_end: PamEndFn = unsafe { load_sym(lib.0, b"pam_end\0")? };
    let pam_strerror: Option<PamStrerrorFn> =
        unsafe { load_sym(lib.0, b"pam_strerror\0").ok() };

    let conv = PamConv {
        conv: Some(pam_conv_callback),
        appdata_ptr: pw_cstr_bytes.as_ptr() as *mut c_void,
    };

    let mut pamh: *mut c_void = ptr::null_mut();
    let start_rc = unsafe {
        pam_start(
            c_service.as_ptr(),
            c_user.as_ptr(),
            &conv as *const PamConv,
            &mut pamh,
        )
    };

    if start_rc != PAM_SUCCESS || pamh.is_null() {
        let msg = format!("pam_start failed (code {start_rc})");
        if !pamh.is_null() {
            unsafe {
                pam_end(pamh, start_rc);
            }
        }
        return Err(msg);
    }

    let auth_rc = unsafe { pam_authenticate(pamh, 0) };
    let err_detail = if auth_rc != PAM_SUCCESS {
        pam_strerror.and_then(|f| unsafe {
            let p = f(pamh, auth_rc);
            if p.is_null() {
                None
            } else {
                Some(CStr::from_ptr(p).to_string_lossy().into_owned())
            }
        })
    } else {
        None
    };

    unsafe {
        pam_end(pamh, auth_rc);
    }

    if auth_rc == PAM_SUCCESS {
        Ok(())
    } else {
        Err(err_detail.unwrap_or_else(|| format!("PAM authentication failed (code {auth_rc})")))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn zeroize_clears_buffer() {
        let mut secret = b"super_secret_pw\0".to_vec();
        zeroize_bytes(&mut secret);
        assert!(secret.iter().all(|&b| b == 0));
    }

    #[test]
    fn resolves_current_username() {
        let user = current_username().expect("should resolve current uid");
        assert!(!user.is_empty());
    }
}
