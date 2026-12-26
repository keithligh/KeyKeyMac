/*
 * keykey_engine_ffi.h
 *
 * C99 / Objective-C / Swift Bridging-Header for EngineRust (libkeykey_engine.a)
 * Derived 1:1 from KeyKeyWin v1.0.16 EngineRust/src/ffi.rs & KeyKeyEngine.h.
 * KeyKeyWin created by Keith Li. MIT License.
 *
 * Memory rule: Every KkBytes returned by any kk_* function MUST be freed with
 * kk_bytes_free(buf). All string inputs are UTF-8 byte slices (ptr + byte_len);
 * they do NOT need NUL termination.
 */

#ifndef KEYKEY_ENGINE_FFI_H
#define KEYKEY_ENGINE_FFI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Opaque Rust handles */
typedef struct KkRuntime KkRuntime;
typedef struct KkSession KkSession;
typedef struct KkPlist   KkPlist;

/* Owned byte buffer allocated by Rust; release via kk_bytes_free(). */
typedef struct KkBytes {
    uint8_t *ptr;
    size_t   len;
    size_t   cap;
} KkBytes;

/* OpenVanilla / KeyKey canonical non-printable key codes (OVKeyCode) */
enum {
    KK_KEY_HOME      = 1,
    KK_KEY_END       = 4,
    KK_KEY_BACKSPACE = 8,
    KK_KEY_TAB       = 9,
    KK_KEY_PAGE_UP   = 11,
    KK_KEY_PAGE_DOWN = 12,
    KK_KEY_RETURN    = 13,
    KK_KEY_ESC       = 27,
    KK_KEY_LEFT      = 28,
    KK_KEY_RIGHT     = 29,
    KK_KEY_UP        = 30,
    KK_KEY_DOWN      = 31,
    KK_KEY_SPACE     = 32,
    KK_KEY_DELETE    = 127
};

/* OpenVanilla / KeyKey modifier bitmask (OVKeyMask) */
enum {
    KK_MOD_ALT         = 0x0001u,
    KK_MOD_OPT         = 0x0002u,
    KK_MOD_ALT_OPT     = 0x0003u,
    KK_MOD_CTRL        = 0x0004u,
    KK_MOD_SHIFT       = 0x0008u,
    KK_MOD_COMMAND     = 0x0010u,
    KK_MOD_NUMLOCK     = 0x0020u, /* Set for physical Numpad keys (0-9, ., +, -, *, /) */
    KK_MOD_CAPSLOCK    = 0x0040u,
    KK_MOD_DIRECT_TEXT = 0x0080u
};

/* -------------------------------------------------------------------------
 * Memory & Diagnostics
 * ------------------------------------------------------------------------- */

void    kk_bytes_free(KkBytes buf);
KkBytes kk_sqlite_runtime_version(void);
KkBytes kk_compose_bopomofo_keys(
    const uint8_t *layout_ptr, size_t layout_len,
    const uint8_t *keys_ptr,   size_t keys_len);

/* -------------------------------------------------------------------------
 * Engine Runtime (shared per process; thread-safe when guarded by a mutex)
 * ------------------------------------------------------------------------- */

KkRuntime *kk_runtime_create(
    const uint8_t *data_dir_ptr, size_t data_dir_len,
    const uint8_t *user_dir_ptr, size_t user_dir_len,
    const uint8_t *locale_ptr,   size_t locale_len,
    KkBytes       *out_err);

void     kk_runtime_destroy(KkRuntime *rt);
KkBytes  kk_runtime_database_version(const KkRuntime *rt);
int32_t  kk_runtime_is_mmap_active(const KkRuntime *rt);
uint64_t kk_runtime_unigram_count(const KkRuntime *rt);
uint64_t kk_runtime_bigram_count(const KkRuntime *rt);

/* force: 0=throttled, 1=force reload, 2=check file stamps immediately */
int32_t  kk_runtime_check_reload(KkRuntime *rt, int32_t force, int32_t signaled);

KkBytes  kk_runtime_get_appearance(const KkRuntime *rt);
KkBytes  kk_runtime_available_ims(const KkRuntime *rt);
KkBytes  kk_runtime_primary_im(const KkRuntime *rt);
KkBytes  kk_runtime_primary_im_localized(const KkRuntime *rt);
int32_t  kk_runtime_set_primary_im(KkRuntime *rt, const uint8_t *id_ptr, size_t id_len);
KkBytes  kk_runtime_cycle_next_im(KkRuntime *rt);

int32_t  kk_runtime_is_sc_enabled(const KkRuntime *rt);
int32_t  kk_runtime_toggle_sc(KkRuntime *rt);
int32_t  kk_runtime_set_sc_enabled(KkRuntime *rt, int32_t enabled);

KkBytes  kk_runtime_active_reverse_lookup(const KkRuntime *rt);
int32_t  kk_runtime_set_reverse_lookup(KkRuntime *rt, const uint8_t *id_ptr, size_t id_len);

KkBytes  kk_runtime_symbol_categories(const KkRuntime *rt);
KkBytes  kk_runtime_convert_output_filters(
    const KkRuntime *rt, const uint8_t *text_ptr, size_t text_len);

/* -------------------------------------------------------------------------
 * Input Session (one per active IMKInputController / text client context)
 * ------------------------------------------------------------------------- */

KkSession *kk_session_create(void);
void       kk_session_destroy(KkSession *s);
void       kk_session_activate(KkSession *s, KkRuntime *rt);
void       kk_session_deactivate(KkSession *s, KkRuntime *rt);
void       kk_session_clear(KkSession *s);

int32_t    kk_session_is_composing(const KkSession *s);
int32_t    kk_session_is_candidate_visible(const KkSession *s);
KkBytes    kk_session_residue_text(const KkSession *s, const KkRuntime *rt);
KkBytes    kk_session_shift_toggle_raw_text(const KkSession *s, const KkRuntime *rt);

int32_t    kk_session_test_key(
    KkSession *s, KkRuntime *rt, uint32_t key_code, uint32_t mods);
void       kk_session_note_passthrough_key(
    KkSession *s, uint32_t key_code, uint32_t mods);

KkBytes    kk_session_dismiss_associated_if_any(KkSession *s, const KkRuntime *rt);

KkBytes    kk_session_handle_key(
    KkSession *s, KkRuntime *rt,
    uint32_t key_code, uint32_t mods,
    const uint8_t *direct_ptr, size_t direct_len);

KkBytes    kk_session_highlight_candidate(
    KkSession *s, KkRuntime *rt, size_t global_idx);
KkBytes    kk_session_select_candidate(
    KkSession *s, KkRuntime *rt, size_t page_local_idx);
KkBytes    kk_session_change_page(
    KkSession *s, KkRuntime *rt, int32_t next_page);
KkBytes    kk_session_cancel_candidates(KkSession *s, KkRuntime *rt);

KkBytes    kk_session_commit_direct(
    KkSession *s, KkRuntime *rt,
    const uint8_t *text_ptr, size_t text_len);
KkBytes    kk_session_repeat_last_commit(KkSession *s, KkRuntime *rt);
KkBytes    kk_session_snapshot(
    const KkSession *s, const KkRuntime *rt, int32_t handled);

/* -------------------------------------------------------------------------
 * User Phrase & Exclusion Database Bridge (Preferences App)
 * ------------------------------------------------------------------------- */

int32_t kk_phrase_get_count(const uint8_t *db_ptr, size_t db_len);
KkBytes kk_phrase_get_row(const uint8_t *db_ptr, size_t db_len, int32_t row_index);
KkBytes kk_phrase_get_all(const uint8_t *db_ptr, size_t db_len);

/* Returns '|'-delimited readings for a single Hanzi from system lexicon/KLM */
KkBytes kk_phrase_get_readings_for_char(
    const uint8_t *sys_db_ptr, size_t sys_db_len,
    const uint8_t *ch_ptr,     size_t ch_len);

int32_t kk_phrase_add_or_update(
    const uint8_t *db_ptr,      size_t db_len,
    const uint8_t *phrase_ptr,  size_t phrase_len,
    const uint8_t *reading_ptr, size_t reading_len);

int32_t kk_phrase_delete_row(const uint8_t *db_ptr, size_t db_len, int32_t row_index);
int32_t kk_phrase_delete_phrase(
    const uint8_t *db_ptr,      size_t db_len,
    const uint8_t *phrase_ptr,  size_t phrase_len,
    const uint8_t *reading_ptr, size_t reading_len);

int32_t kk_phrase_import_file(
    const uint8_t *db_ptr,   size_t db_len,
    const uint8_t *file_ptr, size_t file_len);
int32_t kk_phrase_export_file(
    const uint8_t *db_ptr,   size_t db_len,
    const uint8_t *file_ptr, size_t file_len);

int32_t kk_phrase_get_exclusion_count(const uint8_t *db_ptr, size_t db_len);
KkBytes kk_phrase_get_exclusion_row(const uint8_t *db_ptr, size_t db_len, int32_t row_index);
int32_t kk_phrase_add_exclusion(
    const uint8_t *db_ptr,      size_t db_len,
    const uint8_t *phrase_ptr,  size_t phrase_len,
    const uint8_t *reading_ptr, size_t reading_len);
int32_t kk_phrase_remove_exclusion(
    const uint8_t *db_ptr,      size_t db_len,
    const uint8_t *phrase_ptr,  size_t phrase_len,
    const uint8_t *reading_ptr, size_t reading_len);

/* -------------------------------------------------------------------------
 * Atomic Apple XML Plist Helper
 * ------------------------------------------------------------------------- */

KkPlist *kk_plist_open(const uint8_t *path_ptr, size_t path_len, int32_t read_if_exists);
void     kk_plist_destroy(KkPlist *p);
void     kk_plist_set_string(
    KkPlist *p,
    const uint8_t *k_ptr, size_t k_len,
    const uint8_t *v_ptr, size_t v_len);
KkBytes  kk_plist_get_string(KkPlist *p, const uint8_t *k_ptr, size_t k_len);
int32_t  kk_plist_write(KkPlist *p);

#ifdef __cplusplus
}
#endif

#endif /* KEYKEY_ENGINE_FFI_H */
