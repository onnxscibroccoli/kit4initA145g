use std::ffi::{CStr, CString, c_char, c_int};
use std::fs;
use std::slice;
use std::sync::{Mutex, Once};

use jni::JNIEnv;
use jni::objects::{JClass, JString};
use jni::sys::{jint, jstring};

static LOGGER_INIT: Once = Once::new();
static LAST_ERROR: Mutex<Option<CString>> = Mutex::new(None);
static VERSION_STR: &[u8] = b"libksud-a146u-samsung-v2.2-jni\0";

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

fn set_last_error(msg: impl Into<String>) {
    let cleaned = msg.into().replace('\0', " ");
    if let Ok(mut guard) = LAST_ERROR.lock() {
        *guard = CString::new(cleaned).ok();
    }
}

fn clear_last_error() {
    if let Ok(mut guard) = LAST_ERROR.lock() {
        *guard = None;
    }
}

fn get_last_error_string() -> String {
    LAST_ERROR
        .lock()
        .ok()
        .and_then(|g| g.as_ref().map(|s| s.to_string_lossy().into_owned()))
        .unwrap_or_default()
}

fn load_module_bytes(data: &[u8], params: &CStr) -> c_int {
    clear_last_error();
    match ksuinit::load_module(data, params) {
        Ok(()) => {
            log::info!("kernelsu.ko loaded successfully via ksuinit::load_module");
            0
        }
        Err(err) => {
            let msg = format!("{err:#}");
            log::error!("ksuinit::load_module failed: {msg}");
            set_last_error(msg);
            -1
        }
    }
}

// =========================================================================
// C ABI Exports
// =========================================================================

#[unsafe(no_mangle)]
pub extern "C" fn ksud_a146u_version() -> *const c_char {
    VERSION_STR.as_ptr().cast::<c_char>()
}

#[unsafe(no_mangle)]
pub extern "C" fn ksud_last_error() -> *const c_char {
    static EMPTY: &[u8] = b"\0";
    if let Ok(guard) = LAST_ERROR.lock() {
        if let Some(ref s) = *guard {
            return s.as_ptr();
        }
    }
    EMPTY.as_ptr().cast::<c_char>()
}

#[unsafe(no_mangle)]
pub extern "C" fn ksud_has_kernelsu() -> c_int {
    ensure_logger();
    if ksuinit::has_kernelsu() { 1 } else { 0 }
}

#[unsafe(no_mangle)]
pub extern "C" fn ksud_init() -> c_int {
    ensure_logger();
    clear_last_error();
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
        set_last_error("ksud_load_module_mem: invalid buffer");
        return -libc::EINVAL;
    }

    let data = unsafe { slice::from_raw_parts(buf, len) };
    let c_params = if params.is_null() {
        c""
    } else {
        unsafe { CStr::from_ptr(params) }
    };

    load_module_bytes(data, c_params)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ksud_load_module_file(
    ko_path: *const c_char,
    params: *const c_char,
) -> c_int {
    ensure_logger();
    clear_last_error();
    if ko_path.is_null() {
        set_last_error("ksud_load_module_file: null ko_path");
        return -libc::EINVAL;
    }

    let path_str = match unsafe { CStr::from_ptr(ko_path) }.to_str() {
        Ok(s) if !s.is_empty() => s,
        _ => {
            set_last_error("ksud_load_module_file: invalid UTF-8 or empty path");
            return -libc::EINVAL;
        }
    };

    let data = match fs::read(path_str) {
        Ok(bytes) => bytes,
        Err(err) => {
            set_last_error(format!("cannot read {path_str}: {err}"));
            return -libc::ENOENT;
        }
    };

    let c_params = if params.is_null() {
        c""
    } else {
        unsafe { CStr::from_ptr(params) }
    };

    load_module_bytes(&data, c_params)
}

// =========================================================================
// JNI Exports for /system/bin/app_process DEFEX-Safe Loader
// Class: org.onnxscibroccoli.kernelsu.KsuA146uLoader
// =========================================================================

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_onnxscibroccoli_kernelsu_KsuA146uLoader_nativeVersion<'local>(
    env: JNIEnv<'local>,
    _class: JClass<'local>,
) -> jstring {
    ensure_logger();
    let s = CStr::from_bytes_with_nul(VERSION_STR)
        .map(|c| c.to_string_lossy().into_owned())
        .unwrap_or_else(|_| "libksud-a146u".to_owned());
    env.new_string(s)
        .map(|js| js.into_raw())
        .unwrap_or(std::ptr::null_mut())
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_onnxscibroccoli_kernelsu_KsuA146uLoader_nativeLastError<'local>(
    env: JNIEnv<'local>,
    _class: JClass<'local>,
) -> jstring {
    ensure_logger();
    env.new_string(get_last_error_string())
        .map(|js| js.into_raw())
        .unwrap_or(std::ptr::null_mut())
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_onnxscibroccoli_kernelsu_KsuA146uLoader_nativeInit<'local>(
    _env: JNIEnv<'local>,
    _class: JClass<'local>,
) -> jint {
    ksud_init() as jint
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_onnxscibroccoli_kernelsu_KsuA146uLoader_nativeHasKernelSU<'local>(
    _env: JNIEnv<'local>,
    _class: JClass<'local>,
) -> jint {
    ksud_has_kernelsu() as jint
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_org_onnxscibroccoli_kernelsu_KsuA146uLoader_nativeLoadModuleFile<
    'local,
>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    j_ko_path: JString<'local>,
    j_params: JString<'local>,
) -> jint {
    ensure_logger();
    clear_last_error();

    let ko_path: String = match env.get_string(&j_ko_path) {
        Ok(s) => s.into(),
        Err(err) => {
            set_last_error(format!("JNI get_string(ko_path) failed: {err}"));
            return -libc::EINVAL;
        }
    };

    let params: String = if j_params.is_null() {
        String::new()
    } else {
        match env.get_string(&j_params) {
            Ok(s) => s.into(),
            Err(err) => {
                set_last_error(format!("JNI get_string(params) failed: {err}"));
                return -libc::EINVAL;
            }
        }
    };

    let data = match fs::read(&ko_path) {
        Ok(bytes) => bytes,
        Err(err) => {
            set_last_error(format!("cannot read {ko_path}: {err}"));
            return -libc::ENOENT;
        }
    };

    let c_params = match CString::new(params) {
        Ok(c) => c,
        Err(err) => {
            set_last_error(format!("invalid params NUL byte: {err}"));
            return -libc::EINVAL;
        }
    };

    load_module_bytes(&data, &c_params) as jint
}
