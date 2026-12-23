//! Safe RAII macOS FFI wrappers for inbox `/usr/lib/libsqlite3.dylib`,
//! POSIX `mmap` / `localtime_r`, Rust `std::os::unix` metadata/pread (avoiding raw
//! `x86_64` `$INODE64` `struct stat` ABI hazards), and `CoreFoundation.framework`
//! (`CFStringNormalize` NFC + CP950 / Big5-HKSCS encoding checks).
//!
//! Zero external crates: drop-in `#[cfg(target_os = "macos")]` counterpart to `win_ffi.rs`.

use std::ffi::{CStr, CString};
use std::fs::{self, File};
use std::os::raw::{c_char, c_double, c_int, c_void};
use std::os::unix::fs::{FileExt, MetadataExt};
use std::os::unix::io::AsRawFd;
use std::path::Path;
use std::ptr;
use std::sync::OnceLock;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

pub const SQLITE_OK: c_int = 0;
pub const SQLITE_ROW: c_int = 100;
pub const SQLITE_DONE: c_int = 101;

pub const SQLITE_OPEN_READONLY: c_int = 0x0000_0001;
pub const SQLITE_OPEN_READWRITE: c_int = 0x0000_0002;
pub const SQLITE_OPEN_CREATE: c_int = 0x0000_0004;
pub const SQLITE_OPEN_FULLMUTEX: c_int = 0x0001_0000;

const SQLITE_TRANSIENT: usize = usize::MAX; // ((sqlite3_destructor_type)-1)

#[repr(C)]
pub struct Sqlite3Raw {
    _private: [u8; 0],
}

#[repr(C)]
pub struct Sqlite3StmtRaw {
    _private: [u8; 0],
}

#[link(name = "sqlite3")]
extern "C" {
    fn sqlite3_libversion() -> *const c_char;
    fn sqlite3_libversion_number() -> c_int;
    fn sqlite3_open_v2(
        filename: *const c_char,
        pp_db: *mut *mut Sqlite3Raw,
        flags: c_int,
        z_vfs: *const c_char,
    ) -> c_int;
    fn sqlite3_close_v2(db: *mut Sqlite3Raw) -> c_int;
    fn sqlite3_exec(
        db: *mut Sqlite3Raw,
        sql: *const c_char,
        callback: *mut c_void,
        arg: *mut c_void,
        errmsg: *mut *mut c_char,
    ) -> c_int;
    fn sqlite3_free(ptr: *mut c_void);
    fn sqlite3_prepare_v2(
        db: *mut Sqlite3Raw,
        z_sql: *const c_char,
        n_byte: c_int,
        pp_stmt: *mut *mut Sqlite3StmtRaw,
        pz_tail: *mut *const c_char,
    ) -> c_int;
    fn sqlite3_step(stmt: *mut Sqlite3StmtRaw) -> c_int;
    fn sqlite3_reset(stmt: *mut Sqlite3StmtRaw) -> c_int;
    fn sqlite3_clear_bindings(stmt: *mut Sqlite3StmtRaw) -> c_int;
    fn sqlite3_finalize(stmt: *mut Sqlite3StmtRaw) -> c_int;
    fn sqlite3_bind_text(
        stmt: *mut Sqlite3StmtRaw,
        idx: c_int,
        val: *const c_char,
        n_bytes: c_int,
        destructor: usize,
    ) -> c_int;
    fn sqlite3_bind_int64(stmt: *mut Sqlite3StmtRaw, idx: c_int, val: i64) -> c_int;
    fn sqlite3_bind_double(stmt: *mut Sqlite3StmtRaw, idx: c_int, val: c_double) -> c_int;
    fn sqlite3_column_text(stmt: *mut Sqlite3StmtRaw, col: c_int) -> *const u8;
    fn sqlite3_column_bytes(stmt: *mut Sqlite3StmtRaw, col: c_int) -> c_int;
    fn sqlite3_column_int64(stmt: *mut Sqlite3StmtRaw, col: c_int) -> i64;
    fn sqlite3_column_double(stmt: *mut Sqlite3StmtRaw, col: c_int) -> c_double;
    fn sqlite3_changes(db: *mut Sqlite3Raw) -> c_int;
    fn sqlite3_errmsg(db: *mut Sqlite3Raw) -> *const c_char;
    fn sqlite3_busy_timeout(db: *mut Sqlite3Raw, ms: c_int) -> c_int;
}

pub fn sqlite_libversion() -> String {
    unsafe {
        let p = sqlite3_libversion();
        if p.is_null() {
            return String::new();
        }
        CStr::from_ptr(p).to_string_lossy().into_owned()
    }
}

#[allow(dead_code)]
pub fn sqlite_libversion_number() -> i32 {
    unsafe { sqlite3_libversion_number() }
}

pub struct SqliteDb {
    raw: *mut Sqlite3Raw,
}

// SqliteDb is always opened with SQLITE_OPEN_FULLMUTEX and guarded by a Rust Mutex.
unsafe impl Send for SqliteDb {}

impl SqliteDb {
    pub fn open_readonly(path: &str) -> Result<Self, String> {
        Self::open_with_flags(path, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX)
    }

    pub fn open_readwrite_create(path: &str) -> Result<Self, String> {
        Self::open_with_flags(
            path,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
        )
    }

    fn open_with_flags(path: &str, flags: c_int) -> Result<Self, String> {
        let c_path = CString::new(path).map_err(|_| "NUL byte in SQLite path".to_string())?;
        let mut raw: *mut Sqlite3Raw = ptr::null_mut();
        let rc = unsafe { sqlite3_open_v2(c_path.as_ptr(), &mut raw, flags, ptr::null()) };
        if rc != SQLITE_OK || raw.is_null() {
            let err = if !raw.is_null() {
                let msg = unsafe {
                    let p = sqlite3_errmsg(raw);
                    if p.is_null() {
                        format!("sqlite3_open_v2 failed ({rc})")
                    } else {
                        CStr::from_ptr(p).to_string_lossy().into_owned()
                    }
                };
                unsafe {
                    sqlite3_close_v2(raw);
                }
                msg
            } else {
                format!("sqlite3_open_v2 failed ({rc})")
            };
            return Err(err);
        }
        Ok(Self { raw })
    }

    pub fn busy_timeout(&self, ms: i32) {
        unsafe {
            sqlite3_busy_timeout(self.raw, ms);
        }
    }

    pub fn last_error(&self) -> String {
        unsafe {
            let p = sqlite3_errmsg(self.raw);
            if p.is_null() {
                String::new()
            } else {
                CStr::from_ptr(p).to_string_lossy().into_owned()
            }
        }
    }

    pub fn changes(&self) -> i32 {
        unsafe { sqlite3_changes(self.raw) }
    }

    pub fn execute(&self, sql: &str) -> Result<(), String> {
        let c_sql = CString::new(sql).map_err(|_| "NUL byte in SQL".to_string())?;
        let mut err_ptr: *mut c_char = ptr::null_mut();
        let rc = unsafe {
            sqlite3_exec(
                self.raw,
                c_sql.as_ptr(),
                ptr::null_mut(),
                ptr::null_mut(),
                &mut err_ptr,
            )
        };
        if rc != SQLITE_OK {
            let msg = if !err_ptr.is_null() {
                let s = unsafe { CStr::from_ptr(err_ptr).to_string_lossy().into_owned() };
                unsafe {
                    sqlite3_free(err_ptr as *mut c_void);
                }
                s
            } else {
                self.last_error()
            };
            return Err(format!("SQLite exec failed ({rc}): {msg}"));
        }
        if !err_ptr.is_null() {
            unsafe {
                sqlite3_free(err_ptr as *mut c_void);
            }
        }
        Ok(())
    }

    pub fn prepare<'a>(&'a self, sql: &str) -> Result<SqliteStmt<'a>, String> {
        let c_sql = CString::new(sql).map_err(|_| "NUL byte in SQL".to_string())?;
        let mut stmt: *mut Sqlite3StmtRaw = ptr::null_mut();
        let rc = unsafe {
            sqlite3_prepare_v2(self.raw, c_sql.as_ptr(), -1, &mut stmt, ptr::null_mut())
        };
        if rc != SQLITE_OK || stmt.is_null() {
            return Err(format!(
                "SQLite prepare failed ({rc}): {}",
                self.last_error()
            ));
        }
        Ok(SqliteStmt {
            raw: stmt,
            _db: self,
        })
    }

    pub fn has_table(&self, name: &str) -> Result<bool, String> {
        let mut st = self.prepare(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1",
        )?;
        st.bind_text(1, name)?;
        Ok(st.step()? == StepResult::Row)
    }

    pub fn enable_wal_or_fallback(&self) {
        let _ = self.execute("PRAGMA journal_mode = WAL;");
        let _ = self.execute("PRAGMA synchronous = NORMAL;");
    }
}

impl Drop for SqliteDb {
    fn drop(&mut self) {
        if !self.raw.is_null() {
            unsafe {
                sqlite3_close_v2(self.raw);
            }
            self.raw = ptr::null_mut();
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StepResult {
    Row,
    Done,
}

pub struct SqliteStmt<'a> {
    raw: *mut Sqlite3StmtRaw,
    _db: &'a SqliteDb,
}

impl<'a> SqliteStmt<'a> {
    pub fn reset(&mut self) {
        unsafe {
            sqlite3_reset(self.raw);
            sqlite3_clear_bindings(self.raw);
        }
    }

    pub fn bind_text(&mut self, idx: i32, value: &str) -> Result<(), String> {
        let len = i32::try_from(value.len()).map_err(|_| "bind text too large".to_string())?;
        let ptr = if value.is_empty() {
            b"\0".as_ptr() as *const c_char
        } else {
            value.as_ptr() as *const c_char
        };
        let rc = unsafe { sqlite3_bind_text(self.raw, idx, ptr, len, SQLITE_TRANSIENT) };
        if rc != SQLITE_OK {
            return Err(format!("bind_text({idx}) failed ({rc})"));
        }
        Ok(())
    }

    pub fn bind_i64(&mut self, idx: i32, value: i64) -> Result<(), String> {
        let rc = unsafe { sqlite3_bind_int64(self.raw, idx, value) };
        if rc != SQLITE_OK {
            return Err(format!("bind_i64({idx}) failed ({rc})"));
        }
        Ok(())
    }

    pub fn bind_f64(&mut self, idx: i32, value: f64) -> Result<(), String> {
        let rc = unsafe { sqlite3_bind_double(self.raw, idx, value) };
        if rc != SQLITE_OK {
            return Err(format!("bind_f64({idx}) failed ({rc})"));
        }
        Ok(())
    }

    pub fn step(&mut self) -> Result<StepResult, String> {
        let rc = unsafe { sqlite3_step(self.raw) };
        match rc {
            SQLITE_ROW => Ok(StepResult::Row),
            SQLITE_DONE => Ok(StepResult::Done),
            other => Err(format!(
                "sqlite3_step failed ({other}): {}",
                self._db.last_error()
            )),
        }
    }

    pub fn col_text(&self, col: i32) -> String {
        unsafe {
            let p = sqlite3_column_text(self.raw, col);
            if p.is_null() {
                return String::new();
            }
            let len = sqlite3_column_bytes(self.raw, col);
            if len <= 0 {
                return String::new();
            }
            let slice = std::slice::from_raw_parts(p, len as usize);
            String::from_utf8_lossy(slice).into_owned()
        }
    }

    pub fn col_i64(&self, col: i32) -> i64 {
        unsafe { sqlite3_column_int64(self.raw, col) }
    }

    pub fn col_f64(&self, col: i32) -> f64 {
        unsafe { sqlite3_column_double(self.raw, col) }
    }
}

impl<'a> Drop for SqliteStmt<'a> {
    fn drop(&mut self) {
        if !self.raw.is_null() {
            unsafe {
                sqlite3_finalize(self.raw);
            }
            self.raw = ptr::null_mut();
        }
    }
}

// ---------------------------------------------------------------------------
// POSIX libSystem wrappers: mmap / munmap / localtime_r
// ---------------------------------------------------------------------------

const PROT_READ: c_int = 0x01;
const MAP_SHARED: c_int = 0x0001;
const MAP_FAILED: *mut c_void = usize::MAX as *mut c_void;

#[repr(C)]
struct PosixTm {
    tm_sec: c_int,
    tm_min: c_int,
    tm_hour: c_int,
    tm_mday: c_int,
    tm_mon: c_int,
    tm_year: c_int,
    tm_wday: c_int,
    tm_yday: c_int,
    tm_isdst: c_int,
    tm_gmtoff: isize,
    tm_zone: *const c_char,
}

impl Default for PosixTm {
    fn default() -> Self {
        Self {
            tm_sec: 0,
            tm_min: 0,
            tm_hour: 0,
            tm_mday: 1,
            tm_mon: 0,
            tm_year: 70,
            tm_wday: 0,
            tm_yday: 0,
            tm_isdst: 0,
            tm_gmtoff: 0,
            tm_zone: ptr::null(),
        }
    }
}

extern "C" {
    fn mmap(
        addr: *mut c_void,
        len: usize,
        prot: c_int,
        flags: c_int,
        fd: c_int,
        offset: i64,
    ) -> *mut c_void;
    fn munmap(addr: *mut c_void, len: usize) -> c_int;
    fn localtime_r(timep: *const i64, result: *mut PosixTm) -> *mut PosixTm;
}

/// Returns current local `(year, month, day, hour, minute, second)`.
pub fn local_date_time() -> (u16, u16, u16, u16, u16, u16) {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    let mut tm = PosixTm::default();
    let res = unsafe { localtime_r(&secs, &mut tm) };
    if res.is_null() {
        return (1970, 1, 1, 0, 0, 0);
    }
    (
        (tm.tm_year + 1900).max(0) as u16,
        (tm.tm_mon + 1).clamp(1, 12) as u16,
        tm.tm_mday.clamp(1, 31) as u16,
        tm.tm_hour.clamp(0, 23) as u16,
        tm.tm_min.clamp(0, 59) as u16,
        tm.tm_sec.clamp(0, 60) as u16,
    )
}

// ---------------------------------------------------------------------------
// CoreFoundation wrappers: Unicode NFC normalization & CP950 / Big5-HKSCS
// ---------------------------------------------------------------------------

type CFIndex = isize;
type CFStringEncoding = u32;
type CFBoolean = u8;

const K_CF_STRING_ENCODING_UTF8: CFStringEncoding = 0x0800_0100;
const K_CF_STRING_ENCODING_DOS_CHINESE_TRAD: CFStringEncoding = 0x0423; // Windows CP950
const K_CF_STRING_ENCODING_BIG5_HKSCS_1999: CFStringEncoding = 0x0A06;
const K_CF_STRING_NORMALIZATION_FORM_C: CFIndex = 2;

#[repr(C)]
#[derive(Clone, Copy)]
struct CFRange {
    location: CFIndex,
    length: CFIndex,
}

#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    fn CFStringCreateWithBytes(
        alloc: *const c_void,
        bytes: *const u8,
        num_bytes: CFIndex,
        encoding: CFStringEncoding,
        is_external_representation: CFBoolean,
    ) -> *const c_void;
    fn CFStringCreateMutableCopy(
        alloc: *const c_void,
        max_length: CFIndex,
        the_string: *const c_void,
    ) -> *mut c_void;
    fn CFStringNormalize(the_string: *mut c_void, the_form: CFIndex);
    fn CFStringGetLength(the_string: *const c_void) -> CFIndex;
    fn CFStringGetBytes(
        the_string: *const c_void,
        range: CFRange,
        encoding: CFStringEncoding,
        loss_byte: u8,
        is_external_representation: CFBoolean,
        buffer: *mut u8,
        max_buf_len: CFIndex,
        used_buf_len: *mut CFIndex,
    ) -> CFIndex;
    fn CFRelease(cf: *const c_void);
}

unsafe fn cfstring_to_utf8(cf: *const c_void) -> Option<String> {
    if cf.is_null() {
        return None;
    }
    let len = CFStringGetLength(cf);
    if len <= 0 {
        return Some(String::new());
    }
    let range = CFRange {
        location: 0,
        length: len,
    };
    let mut used: CFIndex = 0;
    let conv = CFStringGetBytes(
        cf,
        range,
        K_CF_STRING_ENCODING_UTF8,
        0,
        0,
        ptr::null_mut(),
        0,
        &mut used,
    );
    if conv != len || used < 0 {
        return None;
    }
    let mut buf = vec![0u8; used as usize];
    let mut written: CFIndex = 0;
    let conv2 = CFStringGetBytes(
        cf,
        range,
        K_CF_STRING_ENCODING_UTF8,
        0,
        0,
        buf.as_mut_ptr(),
        used,
        &mut written,
    );
    if conv2 != len || written < 0 {
        return None;
    }
    buf.truncate(written as usize);
    String::from_utf8(buf).ok()
}

/// Normalizes a UTF-8 string to Unicode Normalization Form C (NFC) using macOS
/// `CoreFoundation` `CFStringNormalize(..., kCFStringNormalizationFormC)`.
pub fn normalize_nfc(text: &str) -> String {
    if text.is_empty() || text.is_ascii() {
        return text.to_string();
    }
    let Ok(byte_len) = CFIndex::try_from(text.len()) else {
        return text.to_string();
    };
    unsafe {
        let cf = CFStringCreateWithBytes(
            ptr::null(),
            text.as_ptr(),
            byte_len,
            K_CF_STRING_ENCODING_UTF8,
            0,
        );
        if cf.is_null() {
            return text.to_string();
        }
        let mut_cf = CFStringCreateMutableCopy(ptr::null(), 0, cf);
        CFRelease(cf);
        if mut_cf.is_null() {
            return text.to_string();
        }
        CFStringNormalize(mut_cf, K_CF_STRING_NORMALIZATION_FORM_C);
        let out = cfstring_to_utf8(mut_cf as *const c_void);
        CFRelease(mut_cf as *const c_void);
        out.unwrap_or_else(|| text.to_string())
    }
}

/// Returns `true` if every character in `text` can be losslessly represented in CP950 (Big5)
/// without substitution (matching upstream `"BIG-5"` filter).
pub fn is_cp950_encodable(text: &str) -> bool {
    if text.is_empty() || text.is_ascii() {
        return true;
    }
    let Ok(byte_len) = CFIndex::try_from(text.len()) else {
        return false;
    };
    unsafe {
        let cf = CFStringCreateWithBytes(
            ptr::null(),
            text.as_ptr(),
            byte_len,
            K_CF_STRING_ENCODING_UTF8,
            0,
        );
        if cf.is_null() {
            return false;
        }
        let utf16_len = CFStringGetLength(cf);
        let mut used: CFIndex = 0;
        let converted = CFStringGetBytes(
            cf,
            CFRange {
                location: 0,
                length: utf16_len,
            },
            K_CF_STRING_ENCODING_DOS_CHINESE_TRAD,
            0, // lossByte = 0 => strict, stop at first unencodable character
            0,
            ptr::null_mut(),
            0,
            &mut used,
        );
        CFRelease(cf);
        converted == utf16_len && used > 0
    }
}

/// Decodes Traditional Chinese Big5 / CP950 / HKSCS bytes strictly using CoreFoundation.
pub fn decode_cp950_strict(bytes: &[u8]) -> Option<String> {
    if bytes.is_empty() {
        return Some(String::new());
    }
    let byte_len = CFIndex::try_from(bytes.len()).ok()?;
    unsafe {
        let mut cf = CFStringCreateWithBytes(
            ptr::null(),
            bytes.as_ptr(),
            byte_len,
            K_CF_STRING_ENCODING_DOS_CHINESE_TRAD,
            0,
        );
        if cf.is_null() {
            cf = CFStringCreateWithBytes(
                ptr::null(),
                bytes.as_ptr(),
                byte_len,
                K_CF_STRING_ENCODING_BIG5_HKSCS_1999,
                0,
            );
        }
        if cf.is_null() {
            return None;
        }
        let out = cfstring_to_utf8(cf);
        CFRelease(cf);
        out
    }
}

pub fn sleep_ms(ms: u32) {
    std::thread::sleep(Duration::from_millis(ms as u64));
}

pub fn tick_count_ms() -> u64 {
    static START: OnceLock<Instant> = OnceLock::new();
    let elapsed = START.get_or_init(Instant::now).elapsed().as_millis() as u64;
    elapsed.saturating_add(1)
}

fn metadata_mtime_ns(meta: &fs::Metadata) -> u64 {
    (meta.mtime() as u64)
        .wrapping_mul(1_000_000_000)
        .wrapping_add(meta.mtime_nsec() as u64)
}

/// Returns `(mtime_ns, file_size_bytes)` or `None` if file absent.
pub fn file_write_stamp(path: &Path) -> Option<(u64, u64)> {
    let meta = fs::metadata(path).ok()?;
    Some((metadata_mtime_ns(&meta), meta.len()))
}

/// Returns `(dev, ino, mtime_ns, file_size, klm_header_checksum)` atomically from an open file.
pub fn klm_file_cache_identity(path: &Path) -> Option<(u32, u64, u64, u64, u64)> {
    let file = File::open(path).ok()?;
    let meta = file.metadata().ok()?;
    let mut hdr = [0u8; 32];
    file.read_exact_at(&mut hdr, 0).ok()?;
    let checksum = u64::from_le_bytes(hdr[24..32].try_into().ok()?);
    Some((
        meta.dev() as u32,
        meta.ino(),
        metadata_mtime_ns(&meta),
        meta.len(),
        checksum,
    ))
}

/// Atomically replaces `dst` with `src` using POSIX `rename(2)` with retry.
pub fn move_file_replace_with_retry(
    src: &Path,
    dst: &Path,
    retries: u32,
    delay_ms: u32,
) -> Result<(), u32> {
    let mut last_err = 1u32;
    for attempt in 0..=retries {
        match fs::rename(src, dst) {
            Ok(()) => return Ok(()),
            Err(e) => {
                last_err = e.raw_os_error().unwrap_or(1) as u32;
                if attempt < retries {
                    sleep_ms(delay_ms);
                    continue;
                }
            }
        }
    }
    Err(last_err)
}

/// Zero-copy read-only POSIX `mmap(PROT_READ, MAP_SHARED)` shared across processes.
pub struct ReadOnlyMmap {
    base_ptr: *const u8,
    len: usize,
    dev: u32,
    ino: u64,
    mtime_ns: u64,
}

unsafe impl Send for ReadOnlyMmap {}
unsafe impl Sync for ReadOnlyMmap {}

impl ReadOnlyMmap {
    pub fn open(path: &Path) -> Result<Self, String> {
        let file = File::open(path)
            .map_err(|e| format!("open failed for '{}': {e}", path.display()))?;
        let meta = file
            .metadata()
            .map_err(|e| format!("fstat failed for '{}': {e}", path.display()))?;
        let file_size = meta.len();
        if file_size == 0 {
            return Err(format!("Empty mmap file '{}'", path.display()));
        }
        let len = isize::try_from(file_size)
            .map_err(|_| format!("Mmap file exceeds isize::MAX: '{}'", path.display()))?
            as usize;

        let mapped = unsafe {
            mmap(
                ptr::null_mut(),
                len,
                PROT_READ,
                MAP_SHARED,
                file.as_raw_fd(),
                0,
            )
        };
        let mmap_err = if mapped == MAP_FAILED || mapped.is_null() {
            Some(std::io::Error::last_os_error())
        } else {
            None
        };
        let dev = meta.dev() as u32;
        let ino = meta.ino();
        let mtime_ns = metadata_mtime_ns(&meta);
        drop(file); // POSIX allows closing fd immediately after mmap succeeds.

        if let Some(err) = mmap_err {
            return Err(format!("mmap failed for '{}': {err}", path.display()));
        }

        Ok(Self {
            base_ptr: mapped as *const u8,
            len,
            dev,
            ino,
            mtime_ns,
        })
    }

    pub fn as_bytes(&self) -> &[u8] {
        unsafe { std::slice::from_raw_parts(self.base_ptr, self.len) }
    }

    #[allow(dead_code)]
    pub fn as_slice(&self) -> &[u8] {
        self.as_bytes()
    }

    /// Returns `(dev, ino, mtime_ns, file_size, klm_header_checksum)` captured at map time.
    pub fn file_identity(&self) -> Option<(u32, u64, u64, u64, u64)> {
        let bytes = self.as_bytes();
        let hdr_sum_bytes: [u8; 8] = bytes.get(24..32)?.try_into().ok()?;
        let header_checksum = u64::from_le_bytes(hdr_sum_bytes);
        Some((self.dev, self.ino, self.mtime_ns, self.len as u64, header_checksum))
    }
}

impl Drop for ReadOnlyMmap {
    fn drop(&mut self) {
        if !self.base_ptr.is_null() && self.len > 0 {
            unsafe {
                munmap(self.base_ptr as *mut c_void, self.len);
            }
            self.base_ptr = ptr::null();
            self.len = 0;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_macos_nfc_and_cp950_parity() {
        assert_eq!(normalize_nfc("\u{F900}"), "豈");
        assert_eq!(normalize_nfc("e\u{0301}"), "\u{00E9}");
        assert_eq!(normalize_nfc("𨋢"), "𨋢");

        assert!(is_cp950_encodable("香港測試"));
        assert!(is_cp950_encodable("ASCII 123"));
        assert!(!is_cp950_encodable("𨋢"));
        assert!(!is_cp950_encodable("简体"));

        assert_eq!(
            decode_cp950_strict(&[0xAD, 0xBB, 0xB4, 0xE4]).as_deref(),
            Some("香港")
        );
        assert!(decode_cp950_strict(&[0xAD]).is_none());
    }

    #[test]
    fn test_macos_mmap_and_sqlite_version() {
        assert!(sqlite_libversion_number() >= 3_040_000);
        let tmp = std::env::temp_dir().join(format!("kk_macos_mmap_{}.bin", std::process::id()));
        let mut payload = vec![0u8; 64];
        payload[0..8].copy_from_slice(b"KKLM2026");
        payload[24..32].copy_from_slice(&0x1122_3344_5566_7788u64.to_le_bytes());
        fs::write(&tmp, &payload).unwrap();

        let map = ReadOnlyMmap::open(&tmp).expect("mmap open");
        assert_eq!(map.as_bytes().len(), 64);
        assert_eq!(&map.as_bytes()[0..8], b"KKLM2026");
        assert_eq!(map.file_identity(), klm_file_cache_identity(&tmp));
        drop(map);
        let _ = fs::remove_file(&tmp);
    }

    #[test]
    fn test_appearance_font_size_clamp_11_to_32_and_keyboard_follow_cursor_keys() {
        let data_dir = std::path::PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .parent()
            .expect("repo root")
            .to_path_buf();
        if !data_dir.join("Databases").join("KeyKeyLexicon.klm").is_file() {
            return;
        }
        let tmp_user = std::env::temp_dir().join(format!(
            "kk_macos_appearance_test_{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&tmp_user);
        fs::create_dir_all(&tmp_user).unwrap();
        let plist_path = tmp_user.join("com.keykeywin.KeyKey.plist");

        let write_plist = |body: &str| {
            let xml = format!(
                "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n<dict>\n{}\n</dict>\n</plist>\n",
                body
            );
            fs::write(&plist_path, xml).unwrap();
        };

        let cases: &[(&str, i32)] = &[
            ("<key>CandidateListFontSize</key><string>10</string>", 11),
            ("<key>CandidateListFontSize</key><string>11</string>", 11),
            ("<key>CandidateListFontSize</key><string>14</string>", 14),
            ("<key>CandidateListFontSize</key><string>28</string>", 28),
            ("<key>CandidateListFontSize</key><string>29</string>", 29),
            ("<key>CandidateListFontSize</key><string>32</string>", 32),
            ("<key>CandidateListFontSize</key><string>48</string>", 32),
            ("<key>CandidateListFontSize</key><integer>30</integer>", 30),
            ("<key>CandidateListFontSize</key><string>invalid</string>", 14),
            ("", 14),
        ];
        for (xml_body, expected_pt) in cases {
            write_plist(xml_body);
            let rt = crate::engine::EngineRuntime::initialize(
                data_dir.clone(),
                tmp_user.clone(),
                "zh-HK".to_string(),
            )
            .expect("EngineRuntime::initialize");
            assert_eq!(
                rt.appearance_settings().candidate_font_size,
                *expected_pt,
                "CandidateListFontSize case {:?} expected {}",
                xml_body,
                expected_pt
            );
        }

        // Legacy ShouldKeyboardFollowCursor fallback & canonical KeyboardFormShouldFollowCursor precedence
        write_plist("<key>ShouldKeyboardFollowCursor</key><string>false</string>");
        let rt_legacy = crate::engine::EngineRuntime::initialize(
            data_dir.clone(),
            tmp_user.clone(),
            "zh-HK".to_string(),
        )
        .expect("init legacy follow cursor");
        assert!(!rt_legacy.appearance_settings().keyboard_follow_cursor);

        write_plist(
            "<key>ShouldKeyboardFollowCursor</key><string>false</string><key>KeyboardFormShouldFollowCursor</key><string>true</string>",
        );
        let rt_canonical = crate::engine::EngineRuntime::initialize(
            data_dir,
            tmp_user.clone(),
            "zh-HK".to_string(),
        )
        .expect("init canonical follow cursor");
        assert!(rt_canonical.appearance_settings().keyboard_follow_cursor);

        let _ = fs::remove_dir_all(&tmp_user);
    }
}
