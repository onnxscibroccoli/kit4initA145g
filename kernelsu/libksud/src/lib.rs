use std::ffi::{CStr, c_char, c_int};
use std::fs;
use std::slice;
use std::sync::Once;

static LOGGER_INIT: Once = Once::new();
static VERSION_STR: &[u8] = b"libksud-a146u-samsung-v2.2\0";

fn ensure_logger() {
    LOGGER_INIT.call_once(|| {
        #[cfg(target_os = "android")]
        {
            android_logger::init_once(
                android_logger::Config::default()
                    .with_max_level(log::LevelFilter::Info)
                    .with_tag("libksud-a146u"),
            );
        }
    });
}

#[unsafe(no_mangle)]
pub extern "C" fn ksud_a146u_version() -> *const c_char {
    VERSION_STR.as_ptr().cast::<c_char>()
}

#[unsafe(no_mangle)]
pub extern "C" fn ksud_has_kernelsu() -> c_int {
    ensure_logger();
    if ksuinit::has_kernelsu() { 1 } else { 0 }
}

#[unsafe(no_mangle)]
pub extern "C" fn ksud_init() -> c_int {
    ensure_logger();
    if ksuinit::has_kernelsu() {
        log::info!("ksud_init: KernelSU already active");
        0
    } else {
        log::info!("ksud_init: ready (KernelSU not yet loaded)");
        1
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ksud_load_module_mem(
    buf: *const u8,
    len: usize,
    params: *const c_char,
) -> c_int {
    ensure_logger();
    if buf.is_null() || len == 0 {
        log::error!("ksud_load_module_mem: invalid buffer");
        return -libc::EINVAL;
    }

    let data = unsafe { slice::from_raw_parts(buf, len) };
    let c_params = if params.is_null() {
        c""
    } else {
        unsafe { CStr::from_ptr(params) }
    };

    match ksuinit::load_module(data, c_params) {
        Ok(()) => {
            log::info!("ksud_load_module_mem: kernelsu.ko loaded successfully");
            0
        }
        Err(err) => {
            log::error!("ksud_load_module_mem failed: {err:#}");
            -1
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ksud_load_module_file(
    ko_path: *const c_char,
    params: *const c_char,
) -> c_int {
    ensure_logger();
    if ko_path.is_null() {
        log::error!("ksud_load_module_file: null ko_path");
        return -libc::EINVAL;
    }

    let path_str = match unsafe { CStr::from_ptr(ko_path) }.to_str() {
        Ok(s) if !s.is_empty() => s,
        _ => {
            log::error!("ksud_load_module_file: invalid UTF-8 or empty path");
            return -libc::EINVAL;
        }
    };

    let data = match fs::read(path_str) {
        Ok(bytes) => bytes,
        Err(err) => {
            log::error!("ksud_load_module_file: cannot read {path_str}: {err}");
            return -libc::ENOENT;
        }
    };

    unsafe { ksud_load_module_mem(data.as_ptr(), data.len(), params) }
}
