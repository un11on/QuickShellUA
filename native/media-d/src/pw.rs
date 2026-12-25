//! Zero-build-dep native PipeWire audio monitor capture via runtime `dlopen("libpipewire-0.3.so.0")`.
//!
//! No `bindgen` or `libpipewire-dev` C headers required at compile time.
//! The RT audio `process` callback writes PCM samples into a lock-free atomic ring buffer
//! with zero allocations, zero mutexes, zero panics, and zero I/O.

use crate::spectrum::AtomicRingBuffer;
use std::ffi::{c_char, c_int, c_void, CString};
use std::ptr;
use std::sync::{Arc, OnceLock};

// ---- Verified PipeWire 0.3 / SPA 0.2 ABI constants ----
pub const PW_VERSION_STREAM_EVENTS: u32 = 2;
pub const PW_DIRECTION_INPUT: u32 = 0;
pub const PW_ID_ANY: u32 = u32::MAX;
pub const PW_STREAM_FLAG_AUTOCONNECT: u32 = 1 << 0;
pub const PW_STREAM_FLAG_MAP_BUFFERS: u32 = 1 << 2;
pub const PW_STREAM_FLAG_RT_PROCESS: u32 = 1 << 4;

pub const SPA_TYPE_ID: u32 = 3;
pub const SPA_TYPE_INT: u32 = 4;
pub const SPA_TYPE_OBJECT: u32 = 15;
pub const SPA_TYPE_OBJECT_FORMAT: u32 = 0x40003; // 262147
pub const SPA_PARAM_ENUM_FORMAT: u32 = 3;

pub const SPA_FORMAT_MEDIA_TYPE: u32 = 1;
pub const SPA_FORMAT_MEDIA_SUBTYPE: u32 = 2;
pub const SPA_FORMAT_AUDIO_FORMAT: u32 = 0x10001; // 65537
pub const SPA_FORMAT_AUDIO_RATE: u32 = 0x10003; // 65539
pub const SPA_FORMAT_AUDIO_CHANNELS: u32 = 0x10004; // 65540

pub const SPA_MEDIA_TYPE_AUDIO: u32 = 1;
pub const SPA_MEDIA_SUBTYPE_RAW: u32 = 1;
pub const SPA_AUDIO_FORMAT_S16_LE: u32 = 0x103; // 259

#[repr(C)]
struct PwThreadLoop {
    _opaque: [u8; 0],
}
#[repr(C)]
struct PwLoop {
    _opaque: [u8; 0],
}
#[repr(C)]
struct PwProperties {
    _opaque: [u8; 0],
}
#[repr(C)]
struct PwStream {
    _opaque: [u8; 0],
}

#[repr(C)]
struct SpaChunk {
    offset: u32,
    size: u32,
    stride: i32,
    flags: i32,
}

#[repr(C)]
struct SpaData {
    type_: u32,
    flags: u32,
    fd: i64,
    mapoffset: u32,
    maxsize: u32,
    data: *mut c_void,
    chunk: *mut SpaChunk,
}

#[repr(C)]
struct SpaBuffer {
    n_metas: u32,
    n_datas: u32,
    metas: *mut c_void,
    datas: *mut SpaData,
}

#[repr(C)]
struct PwBuffer {
    buffer: *mut SpaBuffer,
    user_data: *mut c_void,
    size: u64,
    requested: u64,
    time: u64,
}

#[repr(C)]
struct PwStreamEvents {
    version: u32,
    destroy: Option<unsafe extern "C" fn(*mut c_void)>,
    state_changed: Option<unsafe extern "C" fn(*mut c_void, c_int, c_int, *const c_char)>,
    control_info: Option<unsafe extern "C" fn(*mut c_void, u32, *const c_void)>,
    io_changed: Option<unsafe extern "C" fn(*mut c_void, u32, *mut c_void, u32)>,
    param_changed: Option<unsafe extern "C" fn(*mut c_void, u32, *const c_void)>,
    add_buffer: Option<unsafe extern "C" fn(*mut c_void, *mut PwBuffer)>,
    remove_buffer: Option<unsafe extern "C" fn(*mut c_void, *mut PwBuffer)>,
    process: Option<unsafe extern "C" fn(*mut c_void)>,
    drained: Option<unsafe extern "C" fn(*mut c_void)>,
    command: Option<unsafe extern "C" fn(*mut c_void, *const c_void)>,
    trigger_done: Option<unsafe extern "C" fn(*mut c_void)>,
}

type FnPwInit = unsafe extern "C" fn(*mut c_int, *mut *mut *mut c_char);
type FnThreadLoopNew = unsafe extern "C" fn(*const c_char, *const c_void) -> *mut PwThreadLoop;
type FnThreadLoopDestroy = unsafe extern "C" fn(*mut PwThreadLoop);
type FnThreadLoopStart = unsafe extern "C" fn(*mut PwThreadLoop) -> c_int;
type FnThreadLoopStop = unsafe extern "C" fn(*mut PwThreadLoop);
type FnThreadLoopLock = unsafe extern "C" fn(*mut PwThreadLoop);
type FnThreadLoopUnlock = unsafe extern "C" fn(*mut PwThreadLoop);
type FnThreadLoopGetLoop = unsafe extern "C" fn(*mut PwThreadLoop) -> *mut PwLoop;
type FnPropertiesNew = unsafe extern "C" fn(*const c_char, ...) -> *mut PwProperties;
type FnPropertiesSet =
    unsafe extern "C" fn(*mut PwProperties, *const c_char, *const c_char) -> c_int;
type FnStreamNewSimple = unsafe extern "C" fn(
    *mut PwLoop,
    *const c_char,
    *mut PwProperties,
    *const PwStreamEvents,
    *mut c_void,
) -> *mut PwStream;
type FnStreamDestroy = unsafe extern "C" fn(*mut PwStream);
type FnStreamConnect = unsafe extern "C" fn(
    *mut PwStream,
    u32,
    u32,
    u32,
    *mut *const c_void,
    u32,
) -> c_int;
type FnStreamDequeueBuffer = unsafe extern "C" fn(*mut PwStream) -> *mut PwBuffer;
type FnStreamQueueBuffer = unsafe extern "C" fn(*mut PwStream, *mut PwBuffer) -> c_int;

struct PwLib {
    _handle: *mut c_void,
    pw_init: FnPwInit,
    pw_thread_loop_new: FnThreadLoopNew,
    pw_thread_loop_destroy: FnThreadLoopDestroy,
    pw_thread_loop_start: FnThreadLoopStart,
    pw_thread_loop_stop: FnThreadLoopStop,
    pw_thread_loop_lock: FnThreadLoopLock,
    pw_thread_loop_unlock: FnThreadLoopUnlock,
    pw_thread_loop_get_loop: FnThreadLoopGetLoop,
    pw_properties_new: FnPropertiesNew,
    pw_properties_set: FnPropertiesSet,
    pw_stream_new_simple: FnStreamNewSimple,
    pw_stream_destroy: FnStreamDestroy,
    pw_stream_connect: FnStreamConnect,
    pw_stream_dequeue_buffer: FnStreamDequeueBuffer,
    pw_stream_queue_buffer: FnStreamQueueBuffer,
}

// SAFETY: loaded dynamic library handle and function pointers are immutable & thread-safe.
unsafe impl Send for PwLib {}
unsafe impl Sync for PwLib {}

unsafe fn load_sym<T>(handle: *mut c_void, name: &[u8]) -> Option<T> {
    let ptr = unsafe { libc::dlsym(handle, name.as_ptr() as *const c_char) };
    if ptr.is_null() {
        None
    } else {
        Some(unsafe { std::mem::transmute_copy::<*mut c_void, T>(&ptr) })
    }
}

fn pw_lib() -> Option<&'static PwLib> {
    static LIB: OnceLock<Option<PwLib>> = OnceLock::new();
    LIB.get_or_init(|| unsafe {
        let soname = CString::new("libpipewire-0.3.so.0").ok()?;
        let handle = libc::dlopen(soname.as_ptr(), libc::RTLD_LAZY | libc::RTLD_LOCAL);
        if handle.is_null() {
            return None;
        }
        let lib = PwLib {
            _handle: handle,
            pw_init: load_sym(handle, b"pw_init\0")?,
            pw_thread_loop_new: load_sym(handle, b"pw_thread_loop_new\0")?,
            pw_thread_loop_destroy: load_sym(handle, b"pw_thread_loop_destroy\0")?,
            pw_thread_loop_start: load_sym(handle, b"pw_thread_loop_start\0")?,
            pw_thread_loop_stop: load_sym(handle, b"pw_thread_loop_stop\0")?,
            pw_thread_loop_lock: load_sym(handle, b"pw_thread_loop_lock\0")?,
            pw_thread_loop_unlock: load_sym(handle, b"pw_thread_loop_unlock\0")?,
            pw_thread_loop_get_loop: load_sym(handle, b"pw_thread_loop_get_loop\0")?,
            pw_properties_new: load_sym(handle, b"pw_properties_new\0")?,
            pw_properties_set: load_sym(handle, b"pw_properties_set\0")?,
            pw_stream_new_simple: load_sym(handle, b"pw_stream_new_simple\0")?,
            pw_stream_destroy: load_sym(handle, b"pw_stream_destroy\0")?,
            pw_stream_connect: load_sym(handle, b"pw_stream_connect\0")?,
            pw_stream_dequeue_buffer: load_sym(handle, b"pw_stream_dequeue_buffer\0")?,
            pw_stream_queue_buffer: load_sym(handle, b"pw_stream_queue_buffer\0")?,
        };
        (lib.pw_init)(ptr::null_mut(), ptr::null_mut());
        Some(lib)
    })
    .as_ref()
}

pub fn is_available() -> bool {
    pw_lib().is_some()
}

/// Build an 8-byte-aligned binary `spa_pod_object` (`SPA_TYPE_OBJECT_Format` / `SPA_PARAM_EnumFormat`)
/// for raw mono/multi-channel S16_LE audio capture.
///
/// Returned buffer is stored as `Vec<u64>` so its start pointer is guaranteed 8-byte aligned.
pub fn build_audio_format_pod(format: u32, rate: u32, channels: u32) -> Vec<u64> {
    // 5 properties × 24 bytes (6 u32s each) + 8-byte object body header = 128 bytes body
    // Total pod = 8-byte pod header + 128-byte body = 136 bytes (17 u64 words, 8-byte aligned).
    let mut words_u32: Vec<u32> = Vec::with_capacity(34);

    let body_size: u32 = 8 + 5 * 24; // 128 bytes
    // spa_pod header: { size, type }
    words_u32.push(body_size);
    words_u32.push(SPA_TYPE_OBJECT);
    // spa_pod_object_body header: { type, id }
    words_u32.push(SPA_TYPE_OBJECT_FORMAT);
    words_u32.push(SPA_PARAM_ENUM_FORMAT);

    // Helper closure to push one 24-byte (8-byte aligned) spa_pod_prop with 4-byte scalar value
    let mut push_prop = |key: u32, val_type: u32, val: u32| {
        words_u32.push(key);
        words_u32.push(0); // flags
        words_u32.push(4); // value pod size
        words_u32.push(val_type); // value pod type (Id or Int)
        words_u32.push(val); // value payload
        words_u32.push(0); // 4-byte padding to maintain 8-byte SPA alignment
    };

    push_prop(SPA_FORMAT_MEDIA_TYPE, SPA_TYPE_ID, SPA_MEDIA_TYPE_AUDIO);
    push_prop(SPA_FORMAT_MEDIA_SUBTYPE, SPA_TYPE_ID, SPA_MEDIA_SUBTYPE_RAW);
    push_prop(SPA_FORMAT_AUDIO_FORMAT, SPA_TYPE_ID, format);
    push_prop(SPA_FORMAT_AUDIO_RATE, SPA_TYPE_INT, rate);
    push_prop(SPA_FORMAT_AUDIO_CHANNELS, SPA_TYPE_INT, channels);

    debug_assert_eq!(words_u32.len(), 34);
    let mut aligned = Vec::with_capacity(words_u32.len() / 2);
    for pair in words_u32.as_chunks::<2>().0 {
        let w = (pair[0] as u64) | ((pair[1] as u64) << 32);
        aligned.push(w);
    }
    aligned
}

struct RtContext {
    lib: &'static PwLib,
    stream: *mut PwStream,
    ring: Arc<AtomicRingBuffer>,
}

/// Real-time PipeWire audio callback.
/// STRICTLY lock-free, allocation-free, panic-free, and I/O-free!
unsafe extern "C" fn on_process(user_data: *mut c_void) {
    if user_data.is_null() {
        return;
    }
    let ctx = unsafe { &*(user_data as *const RtContext) };
    if ctx.stream.is_null() {
        return;
    }

    let pw_buf = unsafe { (ctx.lib.pw_stream_dequeue_buffer)(ctx.stream) };
    if pw_buf.is_null() {
        return;
    }

    let spa_buf = unsafe { (*pw_buf).buffer };
    if !spa_buf.is_null() {
        let n_datas = unsafe { (*spa_buf).n_datas };
        let datas = unsafe { (*spa_buf).datas };
        if n_datas > 0 && !datas.is_null() {
            let d0 = unsafe { &*datas };
            if !d0.data.is_null() && !d0.chunk.is_null() {
                let chunk = unsafe { &*d0.chunk };
                let offset = chunk.offset as usize;
                let size = chunk.size as usize;
                let maxsize = d0.maxsize as usize;
                if size >= 2 && offset.saturating_add(size) <= maxsize {
                    let base = d0.data as *const u8;
                    let slice = unsafe { std::slice::from_raw_parts(base.add(offset), size) };
                    ctx.ring.push_i16_le(slice);
                }
            }
        }
    }

    unsafe { (ctx.lib.pw_stream_queue_buffer)(ctx.stream, pw_buf) };
}

pub struct PwCapture {
    lib: &'static PwLib,
    thread_loop: *mut PwThreadLoop,
    stream: *mut PwStream,
    ctx: *mut RtContext,
    // Kept boxed so events struct address stays stable for stream lifetime.
    _events: Box<PwStreamEvents>,
}

// SAFETY: PwCapture owns its PipeWire handles and tears them down cleanly on Drop.
unsafe impl Send for PwCapture {}

impl PwCapture {
    pub fn start(ring: Arc<AtomicRingBuffer>) -> Option<Self> {
        let lib = pw_lib()?;

        let loop_name = CString::new("qsua-visualizer").ok()?;
        let thread_loop = unsafe { (lib.pw_thread_loop_new)(loop_name.as_ptr(), ptr::null()) };
        if thread_loop.is_null() {
            return None;
        }

        let pw_loop = unsafe { (lib.pw_thread_loop_get_loop)(thread_loop) };
        if pw_loop.is_null() {
            unsafe { (lib.pw_thread_loop_destroy)(thread_loop) };
            return None;
        }

        // Allocate stream properties and set capture sink monitor metadata
        let props = unsafe { (lib.pw_properties_new)(ptr::null()) };
        if props.is_null() {
            unsafe { (lib.pw_thread_loop_destroy)(thread_loop) };
            return None;
        }
        for (k, v) in [
            ("media.type", "Audio"),
            ("media.category", "Capture"),
            ("media.role", "Music"),
            ("stream.capture.sink", "true"),
            ("node.name", "qsua-visualizer"),
            ("node.latency", "512/44100"),
            ("node.autoconnect", "true"),
        ] {
            if let (Ok(ck), Ok(cv)) = (CString::new(k), CString::new(v)) {
                unsafe { (lib.pw_properties_set)(props, ck.as_ptr(), cv.as_ptr()) };
            }
        }

        let ctx_box = Box::new(RtContext {
            lib,
            stream: ptr::null_mut(),
            ring,
        });
        let ctx_ptr = Box::into_raw(ctx_box);

        let events = Box::new(PwStreamEvents {
            version: PW_VERSION_STREAM_EVENTS,
            destroy: None,
            state_changed: None,
            control_info: None,
            io_changed: None,
            param_changed: None,
            add_buffer: None,
            remove_buffer: None,
            process: Some(on_process),
            drained: None,
            command: None,
            trigger_done: None,
        });

        let stream_name = CString::new("qsua-visualizer").ok()?;
        let stream = unsafe {
            (lib.pw_stream_new_simple)(
                pw_loop,
                stream_name.as_ptr(),
                props,
                &*events as *const PwStreamEvents,
                ctx_ptr as *mut c_void,
            )
        };
        if stream.is_null() {
            unsafe {
                drop(Box::from_raw(ctx_ptr));
                (lib.pw_thread_loop_destroy)(thread_loop);
            }
            return None;
        }

        // Publish stream pointer into RT context BEFORE starting thread loop
        unsafe { (*ctx_ptr).stream = stream };

        let pod = build_audio_format_pod(SPA_AUDIO_FORMAT_S16_LE, 44_100, 1);
        let mut params_ptr: [*const c_void; 1] = [pod.as_ptr() as *const c_void];

        let flags = PW_STREAM_FLAG_AUTOCONNECT
            | PW_STREAM_FLAG_MAP_BUFFERS
            | PW_STREAM_FLAG_RT_PROCESS;

        unsafe { (lib.pw_thread_loop_lock)(thread_loop) };
        let rc = unsafe {
            (lib.pw_stream_connect)(
                stream,
                PW_DIRECTION_INPUT,
                PW_ID_ANY,
                flags,
                params_ptr.as_mut_ptr(),
                1,
            )
        };
        unsafe { (lib.pw_thread_loop_unlock)(thread_loop) };

        if rc < 0 {
            unsafe {
                (lib.pw_stream_destroy)(stream);
                (lib.pw_thread_loop_destroy)(thread_loop);
                drop(Box::from_raw(ctx_ptr));
            }
            return None;
        }

        let start_rc = unsafe { (lib.pw_thread_loop_start)(thread_loop) };
        if start_rc < 0 {
            unsafe {
                (lib.pw_stream_destroy)(stream);
                (lib.pw_thread_loop_destroy)(thread_loop);
                drop(Box::from_raw(ctx_ptr));
            }
            return None;
        }

        Some(Self {
            lib,
            thread_loop,
            stream,
            ctx: ctx_ptr,
            _events: events,
        })
    }
}

impl Drop for PwCapture {
    fn drop(&mut self) {
        // 1. Stop RT loop first so `on_process` can never run again
        unsafe { (self.lib.pw_thread_loop_stop)(self.thread_loop) };
        // 2. Destroy PipeWire stream (immediately removes `qsua-visualizer` node)
        unsafe { (self.lib.pw_stream_destroy)(self.stream) };
        // 3. Destroy thread loop
        unsafe { (self.lib.pw_thread_loop_destroy)(self.thread_loop) };
        // 4. Reclaim RtContext box safely
        unsafe { drop(Box::from_raw(self.ctx)) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spa_pod_audio_format_is_aligned_and_matches_pipewire_abi() {
        let pod = build_audio_format_pod(SPA_AUDIO_FORMAT_S16_LE, 44_100, 1);
        let bytes: Vec<u8> = pod.iter().flat_map(|w| w.to_le_bytes()).collect();

        // 8-byte alignment & exact length (8 header + 8 obj header + 5*24 props = 136 bytes)
        assert_eq!(bytes.len(), 136);
        assert_eq!(bytes.len() % 8, 0);
        assert_eq!((pod.as_ptr() as usize) % 8, 0);

        let u32_at = |off: usize| -> u32 {
            u32::from_le_bytes([bytes[off], bytes[off + 1], bytes[off + 2], bytes[off + 3]])
        };

        // Pod header
        assert_eq!(u32_at(0), 128); // body size
        assert_eq!(u32_at(4), SPA_TYPE_OBJECT);
        // Object body header
        assert_eq!(u32_at(8), SPA_TYPE_OBJECT_FORMAT);
        assert_eq!(u32_at(12), SPA_PARAM_ENUM_FORMAT);
        // Property 1: mediaType = Audio (Id)
        assert_eq!(u32_at(16), SPA_FORMAT_MEDIA_TYPE);
        assert_eq!(u32_at(28), SPA_TYPE_ID);
        assert_eq!(u32_at(32), SPA_MEDIA_TYPE_AUDIO);
        // Property 2: mediaSubtype = Raw (Id)
        assert_eq!(u32_at(40), SPA_FORMAT_MEDIA_SUBTYPE);
        assert_eq!(u32_at(56), SPA_MEDIA_SUBTYPE_RAW);
        // Property 3: AUDIO_format = S16_LE (Id)
        assert_eq!(u32_at(64), SPA_FORMAT_AUDIO_FORMAT);
        assert_eq!(u32_at(80), SPA_AUDIO_FORMAT_S16_LE);
        // Property 4: AUDIO_rate = 44100 (Int)
        assert_eq!(u32_at(88), SPA_FORMAT_AUDIO_RATE);
        assert_eq!(u32_at(100), SPA_TYPE_INT);
        assert_eq!(u32_at(104), 44_100);
        // Property 5: AUDIO_channels = 1 (Int)
        assert_eq!(u32_at(112), SPA_FORMAT_AUDIO_CHANNELS);
        assert_eq!(u32_at(124), SPA_TYPE_INT);
        assert_eq!(u32_at(128), 1);

        // Verify C struct layout offsets match PipeWire 0.3 ABI
        assert_eq!(std::mem::size_of::<PwStreamEvents>(), 96);
        assert_eq!(std::mem::offset_of!(PwStreamEvents, process), 64);
        assert_eq!(std::mem::size_of::<SpaBuffer>(), 24);
        assert_eq!(std::mem::size_of::<SpaData>(), 40);
        assert_eq!(std::mem::size_of::<SpaChunk>(), 16);
    }
}
