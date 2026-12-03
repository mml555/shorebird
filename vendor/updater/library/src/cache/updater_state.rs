// This file deals with the cache / state management for the updater.

use std::path::{Path, PathBuf};

use anyhow::Result;
use serde::{Deserialize, Serialize};

use crate::cache::lifecycle::{BootRecovery, BootSuccess};
use crate::crash_reporting::PENDING_CRASH_FILE_NAME;
use crate::events::PatchEvent;
use crate::network::CreateCrashReportRequest;
use crate::yaml::PatchVerificationMode;

use super::lifecycle::{PatchLifecycle, PatchState};
use super::{disk_io, PatchInfo};

const STATE_FILE_NAME: &str = "state.json";
const CURRENT_SCHEMA_VERSION: u32 = 1;

fn default_schema_version() -> u32 {
    CURRENT_SCHEMA_VERSION
}

fn is_default_schema_version(v: &u32) -> bool {
    *v == CURRENT_SCHEMA_VERSION
}

fn is_false(v: &bool) -> bool {
    !*v
}

/// The most events kept waiting to be sent. A device offline for long enough
/// to queue more drops the oldest, so the state file stays small.
pub const MAX_QUEUED_EVENTS: usize = 50;

/// The most crash dedup hashes retained per release for local deduplication.
pub const MAX_REPORTED_CRASH_HASHES: usize = 64;

/// Files and directories under `cache_dir` that shorebird has ever
/// written. On a release-version change or unparseable state we wipe
/// these and keep going. `state.json` is intentionally absent — it's
/// rewritten in place with the preserved `client_id` (so removing it
/// would lose the only thing we want to carry forward).
///
/// `patches_state.json` is the legacy file from the prior `PatchManager`
/// implementation; carrying it forward would orphan ~few-KB of stale
/// state on every device upgrading through this PR.
// TODO(eseidel): Drop `patches_state.json` from this list two minor
// versions after the release that ships this PR. By that point the
// in-flight devices upgrading from a pre-PR build have all wiped it
// once on their first release-version change, and nothing on disk
// references it anymore.
const SHOREBIRD_OWNED_PATHS: &[&str] = &[
    "patches",
    "pointers.json",
    "patches_state.json",
    PENDING_CRASH_FILE_NAME,
];

/// Records the updater's "state of the world": which patches we have
/// downloaded or installed, which patch booted last, events that need to
/// be reported to the server, etc.
///
/// Per-patch state lives inside [`PatchLifecycle`] (one document per
/// patch number under `{cache}/patches/{N}/state.json`). UpdaterState
/// itself only owns the per-install `client_id` and the event queue; all
/// other patch-related fields are pointers managed by the
/// lifecycle.
// TODO(eseidel): Split the per-release state from the per-install state
// so per-install state isn't reset on release-version change.
#[derive(Debug)]
pub struct UpdaterState {
    /// Persistent app-storage root. Holds `state.json`, `pointers.json`,
    /// and `patches/{N}/` (state.json + dlc.vmcode). The compressed
    /// download bytes live separately under the OS-managed cache dir
    /// (passed to `load_or_new_on_error`); the lifecycle owns both
    /// roots and we don't store the download dir here directly.
    cache_dir: PathBuf,
    lifecycle: PatchLifecycle,
    patch_public_key: Option<String>,
    verification_mode: PatchVerificationMode,
    serialized_state: SerializedState,
    /// Diagnostic-only identity for this in-memory instance. Nothing branches on
    /// it. Exists to make a LOST UPDATE between two concurrent instances
    /// mechanically recognisable rather than inferred: an event queued and saved
    /// by instance A can be silently discarded by a later whole-file save from
    /// instance B, which loaded before that event existed.
    instance_id: u64,
    /// Set when `load_or_new_on_error` had to mint a new `client_id` because
    /// an existing state file was corrupt or held an invalid `client_id` (not
    /// on a fresh install where `state.json` did not exist).
    regenerated_reason: Option<&'static str>,
}

/// Diagnostic-only instance counter.
static NEXT_INSTANCE_ID: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);

fn next_instance_id() -> u64 {
    NEXT_INSTANCE_ID.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
}

/// Cheap fingerprint of what is in memory / about to be written, so two saves can
/// be told apart without dumping whole files.
fn state_fingerprint(st: &SerializedState) -> String {
    use std::hash::{Hash, Hasher};
    let json = serde_json::to_string(st).unwrap_or_default();
    let mut h = std::collections::hash_map::DefaultHasher::new();
    json.hash(&mut h);
    format!("{:016x}", h.finish())
}

/// Appends one diagnostic line.
///
/// DELIBERATELY OUTSIDE the persistence mechanism under investigation: its own
/// file, opened and closed per line, append-only, and taking NO lock that state
/// operations take. Adding shared synchronisation here could serialise the very
/// race being measured and make the defect vanish.
fn state_diag(cache_dir: &Path, line: &str) {
    // Bounded by `diag_log`: rotated at a size cap, failures swallowed.
    crate::diag_log::append(
        &cache_dir.join("state_diag.log"),
        &format!(
            "pid={} tid={:?} {}",
            std::process::id(),
            std::thread::current().id(),
            line
        ),
    );
}

/// UpdaterState fields that are serialized to disk at `{cache}/state.json`.
///
/// Every per-release field on disk (`release_version` here, `pointers.json`,
/// and the per-patch `state.json` files under `patches/`) is wiped when
/// `release_version` changes; `client_id` and `queued_events` are kept. The release version effectively names a
/// unique build of the engine + updater, since the updater ships
/// embedded in the engine — there's no "version range" of updater code
/// that's mutually compatible. On a release-version mismatch, anything
/// we read from disk could have been written by code we don't
/// recognize, so we discard it.
#[derive(Debug, Deserialize, Serialize)]
struct SerializedState {
    #[serde(
        default = "default_schema_version",
        skip_serializing_if = "is_default_schema_version"
    )]
    schema_version: u32,
    /// Stable per-install ID. Survives release-version changes; only
    /// reset when the app is uninstalled. Used for analytics.
    /// <https://shorebird.dev/privacy/>
    #[serde(default)]
    client_id: String,
    /// The release version this cache corresponds to. Mismatch with the
    /// app's reported release version triggers a wipe of all per-release
    /// state.
    #[serde(default)]
    release_version: String,
    /// Events that have not yet been sent to the server, oldest first. Kept
    /// across release-version changes: each event names its own release, and
    /// dropping them would lose installs the server should count. Individual
    /// unparseable entries (e.g. an unknown `EventType` from a newer updater)
    /// are dropped so they do not fail the whole state file.
    #[serde(default, deserialize_with = "deserialize_lossy_events")]
    queued_events: Vec<PatchEvent>,
    /// Whether the app has opted in to crash reporting, updated from
    /// `PatchCheckResponse`. Defaults to false and survives release upgrades.
    #[serde(default, skip_serializing_if = "is_false")]
    crash_reporting_enabled: bool,
    /// `sha256(release + patch + pcs)` hashes of crashes already uploaded for
    /// this release so a crash-looping device reports each stack once.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    reported_crash_hashes: Vec<String>,
    /// One parsed crash report waiting to be uploaded to `/api/v1/patches/crashes`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pending_crash_report: Option<CreateCrashReportRequest>,
}

fn deserialize_lossy_events<'de, D>(
    deserializer: D,
) -> std::result::Result<Vec<PatchEvent>, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let values: Vec<serde_json::Value> = Vec::deserialize(deserializer)?;
    Ok(values
        .into_iter()
        .filter_map(|v| match serde_json::from_value::<PatchEvent>(v) {
            Ok(event) => Some(event),
            Err(e) => {
                shorebird_warn!("Dropping unparseable queued event: {}", e);
                None
            }
        })
        .collect())
}

fn generate_client_id() -> String {
    uuid::Uuid::new_v4().to_string()
}

fn is_valid_client_id(id: &str) -> bool {
    uuid::Uuid::parse_str(id).is_ok_and(|u| !u.is_nil())
}

#[derive(Debug)]
struct InvalidClientIdError;

impl std::fmt::Display for InvalidClientIdError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("invalid client_id in state.json")
    }
}

impl std::error::Error for InvalidClientIdError {}

fn is_not_found(error: &anyhow::Error) -> bool {
    error.chain().any(|cause| {
        cause
            .downcast_ref::<std::io::Error>()
            .is_some_and(|io_error| io_error.kind() == std::io::ErrorKind::NotFound)
    })
}

/// Best-effort extraction of a valid `client_id` from a `state.json` that
/// failed full `SerializedState` deserialization (e.g. due to a schema change
/// in another field or partial corruption).
fn recover_client_id_from_file(path: &Path) -> Option<String> {
    let bytes = std::fs::read(path).ok()?;
    let value: serde_json::Value = serde_json::from_slice(&bytes).ok()?;
    let id = value.get("client_id")?.as_str()?;
    is_valid_client_id(id).then(|| id.to_owned())
}

/// True if `error` is a failure to read the file rather than to parse what
/// was read: a permission error, an I/O error, anything but not-found. iOS
/// refuses reads of protected files while a device that hasn't been unlocked
/// since boot launches the app in the background. The file is fine and will
/// read again later, so it must not be treated as corrupt.
fn is_read_failure(error: &anyhow::Error) -> bool {
    error.chain().any(|cause| {
        if let Some(io_error) = cause.downcast_ref::<std::io::Error>() {
            return io_error.kind() != std::io::ErrorKind::NotFound;
        }
        if let Some(json_error) = cause.downcast_ref::<serde_json::Error>() {
            return json_error.classify() == serde_json::error::Category::Io;
        }
        false
    })
}

/// The selected patch and, if one was rejected on the way, `(patch_number, error)`.
pub type PreparedBoot = (Option<PatchInfo>, Option<(usize, anyhow::Error)>);

impl UpdaterState {
    pub fn client_id(&self) -> String {
        self.serialized_state.client_id.clone()
    }

    /// Returns the reason `client_id` was regenerated on this load, if any,
    /// clearing it so each regeneration is reported at most once.
    pub(crate) fn take_regenerated_reason(&mut self) -> Option<&'static str> {
        self.regenerated_reason.take()
    }
}

/// Per-install fields carried across release-version resets.
struct PreservedState {
    client_id: String,
    queued_events: Vec<PatchEvent>,
    crash_reporting_enabled: bool,
}

impl UpdaterState {
    fn new(
        cache_dir: PathBuf,
        download_dir: PathBuf,
        release_version: String,
        patch_public_key: Option<&str>,
        verification_mode: PatchVerificationMode,
        preserved: PreservedState,
    ) -> Self {
        Self {
            lifecycle: PatchLifecycle::load_or_default(cache_dir.clone(), download_dir),
            cache_dir,
            patch_public_key: patch_public_key.map(|s| s.to_owned()),
            verification_mode,
            instance_id: next_instance_id(),
            serialized_state: SerializedState {
                schema_version: CURRENT_SCHEMA_VERSION,
                client_id: preserved.client_id,
                release_version,
                queued_events: preserved.queued_events,
                crash_reporting_enabled: preserved.crash_reporting_enabled,
                reported_crash_hashes: Vec::new(),
                pending_crash_report: None,
            },
            regenerated_reason: None,
        }
    }

    fn load(
        cache_dir: &Path,
        download_dir: &Path,
        patch_public_key: Option<&str>,
        verification_mode: PatchVerificationMode,
    ) -> Result<Self> {
        let path = cache_dir.join(STATE_FILE_NAME);
        let serialized_state: SerializedState = disk_io::read(&path)?;
        if !is_valid_client_id(&serialized_state.client_id) {
            return Err(anyhow::Error::new(InvalidClientIdError));
        }
        let instance_id = next_instance_id();
        state_diag(
            cache_dir,
            &format!(
                "LOAD instance={} queue_len={} fingerprint={}",
                instance_id,
                serialized_state.queued_events.len(),
                state_fingerprint(&serialized_state),
            ),
        );
        Ok(Self {
            cache_dir: cache_dir.to_path_buf(),
            lifecycle: PatchLifecycle::load_or_default(
                cache_dir.to_path_buf(),
                download_dir.to_path_buf(),
            ),
            patch_public_key: patch_public_key.map(|s| s.to_owned()),
            verification_mode,
            serialized_state,
            instance_id,
            regenerated_reason: None,
        })
    }

    /// Initializes a new UpdaterState and saves it to disk. Wipes the
    /// shorebird-managed files in `cache_dir` and the entire
    /// `download_dir` — used when the release version changes or when
    /// the on-disk state was unparseable.
    ///
    /// We *don't* blanket-wipe `cache_dir` because the embedder may
    /// configure it to be shared with non-shorebird files (the test
    /// suite does this; production engines typically hand us a
    /// dedicated subdir but the API doesn't enforce that). Instead we
    /// enumerate the set of files we've ever written there. Add new
    /// entries to `SHOREBIRD_OWNED_PATHS` when introducing new files
    /// or directories under `cache_dir`.
    fn create_new_and_save(
        cache_dir: &Path,
        download_dir: &Path,
        release_version: &str,
        patch_public_key: Option<&str>,
        verification_mode: PatchVerificationMode,
        preserved: PreservedState,
    ) -> Self {
        for relative in SHOREBIRD_OWNED_PATHS {
            let path = cache_dir.join(relative);
            if !path.exists() {
                continue;
            }
            let result = if path.is_dir() {
                std::fs::remove_dir_all(&path)
            } else {
                std::fs::remove_file(&path)
            };
            if let Err(e) = result {
                shorebird_error!("Failed to wipe {:?} on reset: {:?}", path, e);
            }
        }
        // The download dir is fully shorebird-owned — wipe it whole.
        if download_dir.exists() {
            if let Err(e) = std::fs::remove_dir_all(download_dir) {
                shorebird_error!("Failed to wipe download dir on reset: {:?}", e);
            }
        }

        let mut state = Self::new(
            cache_dir.to_owned(),
            download_dir.to_owned(),
            release_version.to_owned(),
            patch_public_key,
            verification_mode,
            preserved,
        );
        if let Err(e) = state.save() {
            shorebird_warn!("Error saving state {:?}, ignoring.", e);
        }
        state.lifecycle =
            PatchLifecycle::load_or_default(cache_dir.to_path_buf(), download_dir.to_path_buf());
        state
    }

    /// Loads the state in `cache_dir`, or starts a new one (wiping any
    /// per-release files) when the release version changed, there is no
    /// state file, or it doesn't parse.
    ///
    /// Returns an error, touching nothing on disk, when the state file is
    /// there but can't be read (see [`is_read_failure`]). Starting over then
    /// would delete installed patches that are only unreadable for now.
    pub fn load_or_new_on_error(
        cache_dir: &Path,
        download_dir: &Path,
        release_version: &str,
        patch_public_key: Option<&str>,
        verification_mode: PatchVerificationMode,
    ) -> Result<Self> {
        match Self::load(cache_dir, download_dir, patch_public_key, verification_mode) {
            Ok(loaded) => {
                if loaded.serialized_state.release_version != release_version {
                    shorebird_info!(
                        "release_version changed {} -> {}, creating new state",
                        loaded.serialized_state.release_version,
                        release_version
                    );
                    let client_id = loaded.client_id();
                    return Ok(Self::create_new_and_save(
                        cache_dir,
                        download_dir,
                        release_version,
                        patch_public_key,
                        verification_mode,
                        PreservedState {
                            client_id,
                            queued_events: loaded.serialized_state.queued_events,
                            crash_reporting_enabled: loaded
                                .serialized_state
                                .crash_reporting_enabled,
                        },
                    ));
                }
                Ok(loaded)
            }
            Err(e) if is_read_failure(&e) => {
                shorebird_error!(
                    "Can't read state file, leaving installed patches in place: {:#}",
                    e
                );
                Err(e)
            }
            Err(e) => {
                shorebird_info!("No usable state file ({:#}), creating new state.", e);
                let state_path = cache_dir.join(STATE_FILE_NAME);
                let (client_id, regenerated_reason) = if is_not_found(&e) {
                    (generate_client_id(), None)
                } else if e.downcast_ref::<InvalidClientIdError>().is_some() {
                    (generate_client_id(), Some("invalid_client_id"))
                } else if let Some(recovered) = recover_client_id_from_file(&state_path) {
                    shorebird_info!("Recovered client_id from partially readable state file.");
                    (recovered, None)
                } else {
                    (generate_client_id(), Some("corrupt_state"))
                };
                let mut state = Self::create_new_and_save(
                    cache_dir,
                    download_dir,
                    release_version,
                    patch_public_key,
                    verification_mode,
                    PreservedState {
                        client_id,
                        queued_events: Vec::new(),
                        crash_reporting_enabled: false,
                    },
                );
                state.regenerated_reason = regenerated_reason;
                Ok(state)
            }
        }
    }

    /// Saves the top-level (non-patch) state to disk.
    pub fn save(&self) -> Result<()> {
        let fp = state_fingerprint(&self.serialized_state);
        let qlen = self.serialized_state.queued_events.len();
        state_diag(
            &self.cache_dir,
            &format!(
                "SAVE_BEGIN instance={} queue_len={} fingerprint={}",
                self.instance_id, qlen, fp
            ),
        );
        let result = disk_io::write(
            &self.serialized_state,
            &self.cache_dir.join(STATE_FILE_NAME),
        );
        state_diag(
            &self.cache_dir,
            &format!(
                "SAVE_END instance={} queue_len={} fingerprint={} result={}",
                self.instance_id,
                qlen,
                fp,
                if result.is_ok() { "ok" } else { "ERR" }
            ),
        );
        result
    }
}

/// Patch lifecycle accessors — UpdaterState delegates to [`PatchLifecycle`].
impl UpdaterState {
    /// Direct access to the lifecycle. Wrapping every transition in a
    /// forwarding method on UpdaterState would be churn for no reader
    /// benefit, so callers are expected to reach in for transitions
    /// (`decide_start`, `record_download_*`, `mark_bad`, etc). The
    /// boot-lifecycle / install / boot-failure helpers below are kept
    /// as wrappers because they have invariants (e.g. patch number
    /// argument validation, breadcrumb clearing) that a direct caller
    /// would have to know about.
    pub fn lifecycle(&self) -> &PatchLifecycle {
        &self.lifecycle
    }

    /// See [`lifecycle`].
    pub fn lifecycle_mut(&mut self) -> &mut PatchLifecycle {
        &mut self.lifecycle
    }

    /// Records that we are attempting to boot the patch with `patch_number`.
    pub fn record_boot_start_for_patch(&mut self, patch_number: usize) -> Result<()> {
        self.lifecycle.record_boot_start(patch_number)
    }

    /// Records that patch `patch_number` failed to boot. Marks it
    /// `Bad{BootCrash}` and recomputes `next_boot_patch`. Clears the
    /// boot breadcrumb regardless of whether it matched.
    pub fn record_boot_failure_for_patch(&mut self, patch_number: usize) -> Result<()> {
        self.lifecycle.record_boot_failure(patch_number)
    }

    /// C3/C4: threshold-governed recovery at process init. If a prior boot left
    /// its breadcrumb set, that boot recorded neither success nor an explicit
    /// failure — which says the boot did not finish, NOT that the patch is at
    /// fault. Below [`BOOT_FAILURE_THRESHOLD`] this clears the breadcrumb and
    /// lets the patch try again; at the threshold it retires it.
    ///
    /// Returns the patch number if one was RETIRED, `None` if it was retried or
    /// if no boot was in flight.
    ///
    /// [`BOOT_FAILURE_THRESHOLD`]: crate::cache::lifecycle::BOOT_FAILURE_THRESHOLD
    pub fn detect_boot_crash_on_init(&mut self) -> Result<BootRecovery> {
        self.lifecycle.detect_boot_crash_on_init()
    }

    /// Records that the in-flight boot succeeded. Returns the boot recorded:
    /// `None` when the breadcrumb named a patch no longer installed.
    pub fn record_boot_success(&mut self) -> Result<Option<BootSuccess>> {
        self.lifecycle.record_boot_success()
    }

    pub fn currently_booting_patch(&self) -> Option<PatchInfo> {
        self.lifecycle
            .pointers()
            .currently_booting_patch
            .map(|n| self.patch_info(n))
    }

    pub fn boot_started_at(&self) -> Option<u64> {
        self.lifecycle.pointers().boot_started_at
    }

    pub fn last_successfully_booted_patch(&self) -> Option<PatchInfo> {
        self.lifecycle
            .pointers()
            .last_booted_patch
            .map(|n| self.patch_info(n))
    }

    /// The patch this process is using. Backed by the session-scoped
    /// global in `config.rs` — survives server-driven rollback (the
    /// running process is still using the patch) and resets on every
    /// fresh process start.
    pub fn running_patch(&self) -> Option<PatchInfo> {
        crate::config::running_patch_number().map(|n| self.patch_info(n))
    }

    pub fn set_running_patch(&mut self, patch_number: Option<usize>) {
        crate::config::set_running_patch_number(patch_number);
    }

    pub fn next_boot_patch(&mut self) -> Option<PatchInfo> {
        self.lifecycle
            .pointers()
            .next_boot_patch
            .map(|n| self.patch_info(n))
    }

    pub fn next_boot_patch_code_path(&self) -> Option<PathBuf> {
        let n = self.lifecycle.pointers().next_boot_patch?;
        if matches!(
            self.lifecycle.read_state(n),
            Some(PatchState::Installed {
                has_code_artifact: false,
                ..
            })
        ) {
            return None;
        }
        // Resolved, not assumed `dlc.vmcode`: a fork `dlc.assets` patch answers
        // `patches/N/dlc.assets`, from which the engine derives the patch dir
        // while declining to load it as a snapshot (same as `patch_info`).
        Some(self.lifecycle.resolved_artifact_path(n))
    }

    /// Patched assets directory for the boot. After `prepare_next_boot` ran in
    /// this process the answer is the PREPARED patch's (the one attributed and
    /// executed, possibly a fallback), never the on-disk pointer, which an
    /// update can have moved since. Before that, the pointer (legacy flow).
    ///
    /// This is the upstream manifest mechanism (`patches/N/assets/files`). The
    /// fork's own `PatchKind::Assets` payload (`dlc.assets`, unpacked to
    /// `patches/N/flutter_assets`) is a different mechanism: the engine derives
    /// that directory from the returned patch path, so it returns `None` here.
    pub fn next_boot_patch_assets_dir(&self) -> Option<PathBuf> {
        let n = if crate::config::boot_prepared() {
            crate::config::running_patch_number()?
        } else {
            self.lifecycle.pointers().next_boot_patch?
        };
        self.lifecycle.installed_assets_files_dir(n)
    }

    /// Validates that `next_boot_patch` is bootable. On failure, marks
    /// the patch `Bad{ValidationFailed}` and recomputes `next_boot_patch`.
    pub fn validate_next_boot_patch(&mut self) -> Result<()> {
        self.lifecycle
            .validate_next_boot_patch(self.patch_public_key.as_deref(), self.verification_mode)
    }

    /// Validates, selects and ATTRIBUTES the next boot in one transition, and
    /// returns the patch that must actually be executed.
    ///
    /// The invariant, true by construction rather than by ordering luck:
    ///
    ///   currently_booting_patch == the patch number of the returned PatchInfo
    ///
    /// The old boot surface established attribution BEFORE validation, so a
    /// candidate rejected for a bad signature stayed credited; a later
    /// `record_boot_success` then promoted it and `cleanup_older_than` deleted
    /// the fallback that had actually booted. Measured on device in
    /// `selfhost/evidence/p6-signing/ARM_C_EXECUTION_IDENTITY.md`.
    ///
    /// Rejecting a candidate is a NORMAL outcome, not an error: the patch is
    /// tombstoned, the pointer recomputed, and the fallback returned. Failure to
    /// persist that tombstone, or to record the boot start for the selected
    /// patch, propagates — the rejected candidate is never returned.
    pub fn prepare_next_boot(&mut self) -> Result<Option<PatchInfo>> {
        self.prepare_next_boot_reporting()
            .map(|(selected, _)| selected)
    }

    /// [`Self::prepare_next_boot`], also returning the candidate that was
    /// rejected, if any, as `(patch_number, error)`, so the caller can report it
    /// (upstream's `validate_next_boot_patch` queues a `boot_validation` event
    /// for a rejected candidate; the port keeps that on the prepare path).
    pub fn prepare_next_boot_reporting(&mut self) -> Result<PreparedBoot> {
        let candidate = self.next_boot_patch().map(|p| p.number);
        let rejected = match self.validate_next_boot_patch() {
            Ok(()) => None,
            Err(e) => {
                shorebird_info!("Next boot candidate rejected: {:?}", e);
                candidate.map(|n| (n, e))
            }
        };

        // Read the pointer only AFTER validation has had its say.
        let selected = self.next_boot_patch();
        // The process boots base code unless this finishes: a prepare that
        // errors must not leave the running patch (and so the assets dir)
        // naming a patch the engine was told nothing about.
        self.set_running_patch(None);
        crate::config::set_boot_prepared();
        if let Some(patch) = &selected {
            self.record_boot_start_for_patch(patch.number)?;
            self.set_running_patch(Some(patch.number));
        }
        // An upstream-style asset-only patch has no code artifact: it is the
        // running patch (its assets are served) but there is no code path to
        // hand the engine, which then boots the base release's code.
        let code_less = selected.as_ref().is_some_and(|p| {
            matches!(
                self.lifecycle.read_state(p.number),
                Some(PatchState::Installed {
                    has_code_artifact: false,
                    ..
                })
            )
        });
        Ok((if code_less { None } else { selected }, rejected))
    }

    /// Removes the artifacts for `patch_number`, clears the boot breadcrumb
    /// if it names it, and recomputes pointers. Defers removing `assets/` when
    /// `patch_number` is currently running so lazy asset opens stay consistent.
    pub fn uninstall_patch(&mut self, patch_number: usize) -> Result<()> {
        self.lifecycle.uninstall_preserving_running_assets(
            patch_number,
            crate::config::running_patch_number(),
        )
    }

    /// True if `patch_number` is currently in `Bad` state — we tried it
    /// and it failed, and shouldn't be retried within this release.
    pub fn is_known_bad_patch(&self, patch_number: usize) -> bool {
        matches!(
            self.lifecycle.read_state(patch_number),
            Some(PatchState::Bad { .. })
        )
    }

    fn patch_info(&self, n: usize) -> PatchInfo {
        PatchInfo {
            // Resolved, not assumed: this path becomes the engine's
            // `active_path`, and for an assets-only patch it must point at the
            // assets artifact so the engine derives the right patch directory
            // while declining to load it as a snapshot.
            path: self.lifecycle.resolved_artifact_path(n),
            number: n,
        }
    }
}

/// PatchEvent management.
impl UpdaterState {
    /// Adds `event` to the end of the queue, dropping the oldest events if
    /// the queue would hold more than [`MAX_QUEUED_EVENTS`].
    pub fn queue_event(&mut self, event: PatchEvent) -> Result<()> {
        let before = self.serialized_state.queued_events.len();
        // The event's OWN identity, not merely a length delta: a queue that grew
        // by one does not prove which event it grew by.
        let what = format!("{:?}/{:?}", event.identifier, event.outcome);
        let events = &mut self.serialized_state.queued_events;
        events.push(event);
        if events.len() > MAX_QUEUED_EVENTS {
            let excess = events.len() - MAX_QUEUED_EVENTS;
            events.drain(..excess);
        }
        state_diag(
            &self.cache_dir,
            &format!(
                "QUEUE_EVENT instance={} event={} queue_len={}->{} fingerprint={}",
                self.instance_id,
                what,
                before,
                self.serialized_state.queued_events.len(),
                state_fingerprint(&self.serialized_state),
            ),
        );
        self.save()
    }

    pub fn copy_events(&self, limit: usize) -> Vec<PatchEvent> {
        self.serialized_state
            .queued_events
            .iter()
            .take(limit)
            .cloned()
            .collect()
    }

    #[cfg(test)]
    pub fn clear_events(&mut self) -> Result<()> {
        self.serialized_state.queued_events.clear();
        self.save()
    }

    /// Moves ONE queued entry equal to `event` to the BACK of the queue, then
    /// persists. Used when a send fails.
    ///
    /// PORT NOTE: test-only on this branch. Upstream's flusher (`send_queued_events`)
    /// sends oldest first and stops at the first transient failure, and drops
    /// events the server refuses (400/413/422), so it does not rotate. The fork's
    /// production call site was NOT re-expressed; see SELFHOST_PORT_ca91f4b3.md.
    ///
    /// WHY THIS EXISTS — measurement integrity, not tidiness.
    ///
    /// `copy_events` takes the FIRST n. Combined with retain-on-failure, that means
    /// n permanently-failing events at the head form a permanent batch: every flush
    /// retries the same n and nothing behind them is ever sent. With n = 3, three
    /// stuck events censor the queue indefinitely — and the events most likely to
    /// be behind them are the lifecycle records that fleet policy is derived from.
    /// A silently censored numerator is the same failure class as the dedupe
    /// collision and the queue wipe, arrived at a third way.
    ///
    /// Rotating a failed event to the back keeps at-least-once retention — nothing
    /// is dropped — while guaranteeing every queued event eventually reaches the
    /// head. Send order is no longer strictly FIFO; nothing depends on it, since
    /// each event carries its own timestamp and dedupe identity.
    ///
    /// Does NOT bound queue growth while the server is unreachable. That is a
    /// separate concern and deliberately untouched here.
    #[cfg(test)]
    pub fn requeue_failed_event(&mut self, event: &PatchEvent) -> Result<bool> {
        let before = self.serialized_state.queued_events.len();
        let mut rotated = false;
        if let Some(idx) = self
            .serialized_state
            .queued_events
            .iter()
            .position(|queued| queued == event)
        {
            let e = self.serialized_state.queued_events.remove(idx);
            self.serialized_state.queued_events.push(e);
            rotated = true;
        }
        state_diag(
            &self.cache_dir,
            &format!(
                "REQUEUE_FAILED instance={} event={:?}/{:?} rotated={} queue_len={}",
                self.instance_id, event.identifier, event.outcome, rotated, before
            ),
        );
        self.save()?;
        Ok(rotated)
    }

    /// Removes the first queued event equal to `event`, once the server has
    /// it. Does nothing if it's no longer queued (dropped for space).
    ///
    /// THE INVARIANT: a queued event may disappear from durable state only when
    /// THAT EXACT event has been successfully handed off. Upstream's flusher
    /// removes exactly what it sent through this method, so it already holds;
    /// the fork's `acknowledge_sent_event` is now a test-only wrapper. Identity
    /// is full-field equality, so N genuinely duplicate entries need N removals.
    pub fn remove_event(&mut self, event: &PatchEvent) -> Result<()> {
        let before = self.serialized_state.queued_events.len();
        let events = &mut self.serialized_state.queued_events;
        let result = match events.iter().position(|queued| queued == event) {
            Some(index) => {
                events.remove(index);
                self.save()
            }
            None => Ok(()),
        };
        state_diag(
            &self.cache_dir,
            &format!(
                "ACK_EVENT instance={} event={:?}/{:?} removed={} queue_len={}->{}",
                self.instance_id,
                event.identifier,
                event.outcome,
                self.serialized_state.queued_events.len() != before,
                before,
                self.serialized_state.queued_events.len(),
            ),
        );
        result
    }

    /// The fork's name for [`Self::remove_event`], returning whether an entry
    /// was found and removed. Kept so the fork's regression tests port as-is.
    #[cfg(test)]
    pub fn acknowledge_sent_event(&mut self, event: &PatchEvent) -> Result<bool> {
        let before = self.serialized_state.queued_events.len();
        self.remove_event(event)?;
        Ok(self.serialized_state.queued_events.len() != before)
    }
}

/// Crash reporting opt-in and local deduplication state.
impl UpdaterState {
    pub fn crash_reporting_enabled(&self) -> bool {
        self.serialized_state.crash_reporting_enabled
    }

    /// Persists the server-controlled crash reporting opt-in flag.
    /// Turning crash reporting off also drops any unsent crash report.
    pub fn set_crash_reporting_enabled(&mut self, enabled: bool) -> Result<()> {
        let mut changed = false;
        if self.serialized_state.crash_reporting_enabled != enabled {
            self.serialized_state.crash_reporting_enabled = enabled;
            changed = true;
        }
        if !enabled && self.serialized_state.pending_crash_report.is_some() {
            self.serialized_state.pending_crash_report = None;
            changed = true;
        }
        if changed {
            self.save()?;
        }
        Ok(())
    }

    pub fn has_reported_crash(&self, dedup_hash: &str) -> bool {
        self.serialized_state
            .reported_crash_hashes
            .iter()
            .any(|h| h == dedup_hash)
    }

    pub fn pending_crash_report(&self) -> Option<&CreateCrashReportRequest> {
        self.serialized_state.pending_crash_report.as_ref()
    }

    pub fn set_pending_crash_report(
        &mut self,
        report: Option<CreateCrashReportRequest>,
    ) -> Result<()> {
        if self.serialized_state.pending_crash_report != report {
            self.serialized_state.pending_crash_report = report;
            self.save()?;
        }
        Ok(())
    }

    /// Records `dedup_hash` as uploaded (bounded to [`MAX_REPORTED_CRASH_HASHES`])
    /// and clears the matching pending crash report.
    pub fn mark_crash_report_sent(&mut self, dedup_hash: &str) -> Result<()> {
        let hashes = &mut self.serialized_state.reported_crash_hashes;
        if !hashes.iter().any(|h| h == dedup_hash) {
            hashes.push(dedup_hash.to_owned());
            if hashes.len() > MAX_REPORTED_CRASH_HASHES {
                let excess = hashes.len() - MAX_REPORTED_CRASH_HASHES;
                hashes.drain(..excess);
            }
        }
        if self
            .serialized_state
            .pending_crash_report
            .as_ref()
            .is_some_and(|r| r.dedup_hash == dedup_hash)
        {
            self.serialized_state.pending_crash_report = None;
        }
        self.save()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::cache::lifecycle::BadReason;
    use crate::test_utils::install_fake_patch_into;
    use serial_test::serial;
    use tempfile::TempDir;

    fn load(tmp: &TempDir, release_version: &str) -> UpdaterState {
        UpdaterState::load_or_new_on_error(
            tmp.path(),
            &tmp.path().join("downloads"),
            release_version,
            None,
            PatchVerificationMode::default(),
        )
        .unwrap()
    }

    /// Installs `number` and makes it the next boot candidate.
    ///
    /// Ported: upstream removed the test-only `UpdaterState::install_patch`, so
    /// this goes through the lifecycle the way production does
    /// (`install_fake_patch_into`: download, install, promote).
    fn install(state: &mut UpdaterState, _tmp: &TempDir, number: usize) {
        install_fake_patch_into(state, number).unwrap();
        state.save().unwrap();
    }

    const TEST_PUBLIC_KEY: &str = "MIIBCgKCAQEA2wdpEGbuvlPsb9i0qYrfMefJnEw1BHTi8SYZTKrXOvJWmEpPE1hWfbkvYzXu5a96gV1yocF3DMwn04VmRlKhC4AhsD0NL0UNhYhotbKG91Kwi1vAXpHhCdz5gQEBw0K1uB4Jz+zK6WK+31PryYpwLwbyXNqXoY8IAAUQ4STsHYV5w+BMSi8pepWMRd7DR9RHcbNOZlJvdBQ5NxvB4JN4dRMq8cC73ez1P9d7Dfwv3TWY+he9EmuXLT2UivZSlHIrGBa7MFfqyUe2ro0F7Te/B0si12itBbWIqycvqcXjeOPNn6WEpqN7IWjb9LUh162JyYaz5Lb/VeeJX8LKtElccwIDAQAB";

    fn load_with_verification(
        tmp: &TempDir,
        public_key: Option<&str>,
        mode: PatchVerificationMode,
    ) -> UpdaterState {
        UpdaterState::load_or_new_on_error(
            tmp.path(),
            &tmp.path().join("downloads"),
            "1.0.0+1",
            public_key,
            mode,
        )
        .unwrap()
    }

    /// Re-opens the state in Strict mode under `TEST_PUBLIC_KEY`, which nothing
    /// installed by `install()` is signed by. A candidate therefore fails for a
    /// SIGNATURE reason -- the Arm C device defect -- rather than a size one.
    fn reopen_strict(tmp: &TempDir) -> UpdaterState {
        load_with_verification(tmp, Some(TEST_PUBLIC_KEY), PatchVerificationMode::Strict)
    }

    // ---- prepare_next_boot and the assets dir ---------------------------------

    const ASSET_HASH: &str = "68e656b251e67e8358bef8483ab0d51c6619f3e7a1a9f0e75838d41ff368f728";

    /// Writes an upstream-style asset manifest and its one file for patch `n`.
    /// With `write_file` false the manifest names a file that is missing, which
    /// boot validation rejects.
    fn write_assets(state: &UpdaterState, n: usize, write_file: bool) {
        let dir = state.lifecycle.installed_assets_dir(n);
        let files = crate::cache::asset_manifest::asset_files_path(&dir);
        std::fs::create_dir_all(&files).unwrap();
        std::fs::write(
            crate::cache::asset_manifest::manifest_path(&dir),
            format!(r#"{{"version":1,"assets":{{"a.txt":{{"hash":"{ASSET_HASH}","size":13}}}}}}"#),
        )
        .unwrap();
        if write_file {
            std::fs::write(files.join("a.txt"), b"hello, world!").unwrap();
        }
    }

    /// An upstream-style asset-only patch: no code artifact, a manifest and files.
    fn install_asset_only(state: &mut UpdaterState, n: usize) {
        state
            .lifecycle
            .write_state(
                n,
                &PatchState::Installed {
                    signature: None,
                    size: 0,
                    has_code_artifact: false,
                },
            )
            .unwrap();
        write_assets(state, n, true);
        state.save().unwrap();
    }

    fn assets_dir_patch(state: &UpdaterState) -> Option<String> {
        state.next_boot_patch_assets_dir().map(|d| {
            d.components()
                .rev()
                .nth(2)
                .unwrap()
                .as_os_str()
                .to_string_lossy()
                .into_owned()
        })
    }

    #[serial]
    #[test]
    fn prepare_for_an_asset_only_patch_returns_no_code_path_but_serves_its_assets() {
        crate::config::testing_reset_config();
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install_asset_only(&mut state, 1);
        state.lifecycle.promote_to_next_boot(1, None).unwrap();

        // No path: the engine boots the base release's code.
        assert!(state.prepare_next_boot().unwrap().is_none());
        // But the patch is the running one and the breadcrumb is set.
        assert_eq!(state.running_patch().map(|p| p.number), Some(1));
        assert_eq!(state.lifecycle.pointers().currently_booting_patch, Some(1));
        assert_eq!(assets_dir_patch(&state).as_deref(), Some("1"));

        // An update moving the pointer does not move the answer.
        install_asset_only(&mut state, 2);
        state.lifecycle.promote_to_next_boot(2, Some(1)).unwrap();
        assert_eq!(assets_dir_patch(&state).as_deref(), Some("1"));
        crate::config::testing_reset_config();
    }

    #[serial]
    #[test]
    fn assets_dir_follows_a_fallback_to_an_older_patch() {
        crate::config::testing_reset_config();
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install(&mut state, &tmp, 1);
        write_assets(&state, 1, true);
        state.lifecycle.promote_to_next_boot(1, None).unwrap();
        assert_eq!(
            state.prepare_next_boot().unwrap().map(|p| p.number),
            Some(1)
        );
        state.record_boot_success().unwrap();

        // Patch 2 is newer but its asset file is missing, so it is rejected.
        install(&mut state, &tmp, 2);
        write_assets(&state, 2, false);
        state.lifecycle.promote_to_next_boot(2, Some(1)).unwrap();
        let selected = state.prepare_next_boot().unwrap();
        assert_eq!(selected.map(|p| p.number), Some(1));
        assert_eq!(state.running_patch().map(|p| p.number), Some(1));
        assert_eq!(assets_dir_patch(&state).as_deref(), Some("1"));
        crate::config::testing_reset_config();
    }

    #[serial]
    #[test]
    fn assets_dir_is_none_after_a_fallback_to_the_base_release() {
        crate::config::testing_reset_config();
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install(&mut state, &tmp, 1);
        write_assets(&state, 1, false);
        state.lifecycle.promote_to_next_boot(1, None).unwrap();
        assert!(state.prepare_next_boot().unwrap().is_none());
        assert!(state.running_patch().is_none());
        assert!(state.next_boot_patch_assets_dir().is_none());

        // A valid patch landing later moves the pointer, not this boot.
        install(&mut state, &tmp, 2);
        write_assets(&state, 2, true);
        state.lifecycle.promote_to_next_boot(2, None).unwrap();
        assert!(state.next_boot_patch_assets_dir().is_none());
        crate::config::testing_reset_config();
    }

    #[cfg(unix)]
    #[serial]
    #[test]
    fn a_failed_breadcrumb_write_leaves_no_running_patch_or_assets_dir() {
        use std::os::unix::fs::PermissionsExt;
        crate::config::testing_reset_config();
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install(&mut state, &tmp, 1);
        write_assets(&state, 1, true);
        state.lifecycle.promote_to_next_boot(1, None).unwrap();

        // Reads and validation still work; writing pointers.json does not.
        let root = tmp.path();
        std::fs::set_permissions(root, std::fs::Permissions::from_mode(0o555)).unwrap();
        let result = state.prepare_next_boot();
        std::fs::set_permissions(root, std::fs::Permissions::from_mode(0o755)).unwrap();
        if result.is_ok() && unsafe { libc::geteuid() } == 0 {
            // Root: the permission bits do not bind, so the failure cannot be
            // provoked here.
            crate::config::testing_reset_config();
            return;
        }
        assert!(result.is_err(), "the breadcrumb write was expected to fail");
        // The engine was told nothing, so it boots base code: no patch is
        // running and no assets dir is served.
        assert!(state.running_patch().is_none());
        assert!(state.next_boot_patch_assets_dir().is_none());
        crate::config::testing_reset_config();
    }

    #[serial]
    #[test]
    fn legacy_next_path_resolves_a_fork_assets_kind_patch() {
        use crate::cache::lifecycle::PatchKind;
        crate::config::testing_reset_config();
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        let path = state
            .lifecycle
            .installed_artifact_path_for(1, PatchKind::Assets);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, b"zip").unwrap();
        state
            .lifecycle
            .write_state(
                1,
                &PatchState::Installed {
                    signature: None,
                    size: 3,
                    has_code_artifact: true,
                },
            )
            .unwrap();
        state.lifecycle.promote_to_next_boot(1, None).unwrap();
        state.save().unwrap();

        // Legacy flow: validate, then ask for the next-boot path.
        state.validate_next_boot_patch().unwrap();
        let next = state.next_boot_patch_code_path().unwrap();
        assert_eq!(next, path);
        assert!(next.exists());
        assert!(!next.to_string_lossy().ends_with("dlc.vmcode"));
        crate::config::testing_reset_config();
    }

    // ---- prepare_next_boot ---------------------------------------------------
    // Every row asserts BOTH halves -- the returned patch AND the attribution --
    // because the surface this replaces had them agree in the happy path and
    // disagree exactly when a candidate was rejected, which is how the defect
    // survived.

    // Writes the process-global running patch, so it must not overlap the
    // `#[serial]` tests that read it.
    #[serial]
    #[test]
    fn prepare_returns_the_candidate_when_it_validates() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install(&mut state, &tmp, 1);
        install(&mut state, &tmp, 2);

        let selected = state.prepare_next_boot().unwrap();
        assert_eq!(selected.map(|p| p.number), Some(2));
        assert_eq!(state.lifecycle.pointers().currently_booting_patch, Some(2));
        assert_eq!(state.running_patch().map(|p| p.number), Some(2));
    }

    // Writes the process-global running patch, so it must not overlap the
    // `#[serial]` tests that read it.
    #[serial]
    #[test]
    fn prepare_falls_back_and_attributes_the_fallback_not_the_candidate() {
        // THE LOAD-BEARING REGRESSION. Patch 1 known-good, patch 2 present but
        // unverifiable. The old surface credited patch 2 here.
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install(&mut state, &tmp, 1);
        state.lifecycle.record_boot_start(1).unwrap();
        state.lifecycle.record_boot_success().unwrap();
        install(&mut state, &tmp, 2);

        let mut strict = reopen_strict(&tmp);
        let selected = strict.prepare_next_boot().unwrap();

        assert_eq!(
            selected.map(|p| p.number),
            Some(1),
            "must return the fallback, not the rejected candidate"
        );
        assert_eq!(
            strict.lifecycle.pointers().currently_booting_patch,
            Some(1),
            "attribution must name the patch actually selected"
        );
        assert!(
            matches!(
                strict.lifecycle.read_state(2),
                Some(PatchState::Bad {
                    reason: BadReason::ValidationFailed,
                    ..
                })
            ),
            "the rejected candidate must be tombstoned"
        );
    }

    // Writes the process-global running patch, so it must not overlap the
    // `#[serial]` tests that read it.
    #[serial]
    #[test]
    fn prepare_success_after_fallback_keeps_the_fallback_installed() {
        // The consequence the device run exposed: with correct attribution a
        // successful boot promotes patch 1, so cleanup_older_than(1) cannot
        // delete patch 1 and no retention exception is needed.
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install(&mut state, &tmp, 1);
        state.lifecycle.record_boot_start(1).unwrap();
        state.lifecycle.record_boot_success().unwrap();
        install(&mut state, &tmp, 2);

        let mut strict = reopen_strict(&tmp);
        strict.prepare_next_boot().unwrap();
        let success = strict.lifecycle.record_boot_success().unwrap().unwrap();

        assert_eq!(success.patch, 1);
        assert_eq!(strict.lifecycle.pointers().last_booted_patch, Some(1));
        assert!(
            matches!(
                strict.lifecycle.read_state(1),
                Some(PatchState::Installed { .. })
            ),
            "patch 1 must survive: it is what booted"
        );
        assert!(
            strict.lifecycle.installed_artifact_path(1).exists(),
            "the fallback ARTIFACT must survive, not just its state record"
        );
        assert!(matches!(
            strict.lifecycle.read_state(2),
            Some(PatchState::Bad { .. })
        ));
    }

    // Writes the process-global running patch, so it must not overlap the
    // `#[serial]` tests that read it.
    #[serial]
    #[test]
    fn prepare_returns_base_when_the_only_candidate_is_rejected() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install(&mut state, &tmp, 1);

        let mut strict = reopen_strict(&tmp);
        let selected = strict.prepare_next_boot().unwrap();
        assert!(selected.is_none(), "no usable patch means the base release");
        assert_eq!(
            strict.lifecycle.pointers().currently_booting_patch,
            None,
            "the base release must not be attributed to a patch"
        );
        assert_eq!(strict.running_patch().map(|p| p.number), None);
    }

    // Writes the process-global running patch, so it must not overlap the
    // `#[serial]` tests that read it.
    #[serial]
    #[test]
    fn prepare_attribution_survives_a_later_pointer_change() {
        // Why attribution is bound to the RETURNED patch and not re-read later:
        // next_boot_patch may legitimately change after preparation (update
        // thread, promotion). The patch being booted must not.
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install(&mut state, &tmp, 1);

        let selected = state.prepare_next_boot().unwrap();
        assert_eq!(selected.map(|p| p.number), Some(1));

        // A newer patch is installed and promoted before the launch succeeds.
        install(&mut state, &tmp, 3);
        assert_eq!(state.next_boot_patch().map(|p| p.number), Some(3));

        assert_eq!(
            state.lifecycle.pointers().currently_booting_patch,
            Some(1),
            "the patch being booted must not follow a later pointer change"
        );
        let success = state.lifecycle.record_boot_success().unwrap().unwrap();
        assert_eq!(
            success.patch, 1,
            "launch success must credit the patch that ran, not the newest one"
        );
        assert_eq!(state.lifecycle.pointers().last_booted_patch, Some(1));
    }

    #[test]
    fn release_version_change_wipes_patch_state() {
        // Ports `patch_manager.rs::reset_tests::deletes_patches_dir_and_resets_patches_state`.
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install_fake_patch_into(&mut state, 1).unwrap();
        state.save().unwrap();
        assert_eq!(state.next_boot_patch().map(|p| p.number), Some(1));

        let mut next = load(&tmp, "1.0.0+2");
        assert!(next.next_boot_patch().is_none());
    }

    #[test]
    fn release_version_change_wipes_legacy_patches_state_json() {
        // Devices upgrading from the prior `PatchManager` will have a
        // `patches_state.json` left behind in cache_dir from the old
        // code. The new code never reads or writes it, but leaving it
        // on disk would orphan a few KB on every release upgrade.
        // Belongs to the SHOREBIRD_OWNED_PATHS wipe list.
        let tmp = TempDir::new().unwrap();
        let _state = load(&tmp, "1.0.0+1");
        std::fs::write(
            tmp.path().join("patches_state.json"),
            br#"{"legacy":"junk"}"#,
        )
        .unwrap();
        assert!(tmp.path().join("patches_state.json").exists());

        let _next = load(&tmp, "1.0.0+2");
        assert!(
            !tmp.path().join("patches_state.json").exists(),
            "legacy patches_state.json should be wiped on release-version change"
        );
    }

    #[test]
    fn release_version_change_wipes_download_dir() {
        // The cache-rooted download dir is per-release just like the
        // persistent patches/ tree. A release-version mismatch must
        // wipe both — otherwise an in-flight partial download from
        // the prior release could be confused for a current one.
        let tmp = TempDir::new().unwrap();
        let downloads_dir = tmp.path().join("downloads");
        std::fs::create_dir_all(&downloads_dir).unwrap();
        std::fs::write(downloads_dir.join("1"), b"stale prior-release bytes").unwrap();
        std::fs::write(downloads_dir.join("orphan"), b"junk").unwrap();

        // Release-version change triggers a full wipe.
        let _next = load(&tmp, "1.0.0+2");
        assert!(
            !downloads_dir.join("1").exists(),
            "stale prior-release download should be wiped"
        );
        assert!(
            !downloads_dir.join("orphan").exists(),
            "junk in downloads/ should be wiped"
        );
    }

    #[test]
    fn client_id_persists_across_release_changes() {
        let tmp = TempDir::new().unwrap();
        let original = load(&tmp, "1.0.0+1");
        let original_client_id = original.client_id();
        let next = load(&tmp, "1.0.0+2");
        assert_eq!(next.client_id(), original_client_id);
    }

    fn event(patch_number: usize) -> PatchEvent {
        PatchEvent {
            app_id: "app_id".to_string(),
            arch: "aarch64".to_string(),
            client_id: "client_id".to_string(),
            identifier: crate::events::EventType::PatchInstallSuccess,
            patch_number,
            platform: "android".to_string(),
            release_version: "1.0.0+1".to_string(),
            host_bundle_id: None,
            host_version: None,
            timestamp: 1,
            message: None,
            failure_category: None,
            event_id: Some(format!("id-{patch_number}")),
            outcome: None,
            ambiguous_attempt_count: None,
            boot_failure_threshold: None,
            boot_started_at: None,
            updater_revision: "test".to_string(),
            kind: None,
        }
    }

    #[test]
    fn queued_events_persist_across_release_changes() {
        let tmp = TempDir::new().unwrap();
        let mut original = load(&tmp, "1.0.0+1");
        original.queue_event(event(1)).unwrap();
        let next = load(&tmp, "1.0.0+2");
        assert_eq!(next.copy_events(10), vec![event(1)]);
    }

    #[test]
    fn queue_drops_oldest_past_the_limit() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        for n in 0..MAX_QUEUED_EVENTS + 2 {
            state.queue_event(event(n)).unwrap();
        }
        let events = load(&tmp, "1.0.0+1").copy_events(MAX_QUEUED_EVENTS + 2);
        assert_eq!(events.len(), MAX_QUEUED_EVENTS);
        assert_eq!(events[0], event(2));
        assert_eq!(events[MAX_QUEUED_EVENTS - 1], event(MAX_QUEUED_EVENTS + 1));
    }

    #[test]
    fn remove_event_removes_only_that_event() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        state.queue_event(event(1)).unwrap();
        state.queue_event(event(2)).unwrap();
        state.remove_event(&event(1)).unwrap();
        // Removing an event that's gone already is a no-op.
        state.remove_event(&event(1)).unwrap();
        assert_eq!(load(&tmp, "1.0.0+1").copy_events(10), vec![event(2)]);
    }

    #[test]
    fn corrupt_state_file_creates_new_state() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install_fake_patch_into(&mut state, 1).unwrap();
        state.save().unwrap();

        std::fs::write(tmp.path().join(STATE_FILE_NAME), "garbage").unwrap();

        let mut reloaded = load(&tmp, "1.0.0+2");
        assert!(reloaded.next_boot_patch().is_none());
    }

    #[test]
    fn unreadable_state_file_keeps_installed_patches() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install_fake_patch_into(&mut state, 1).unwrap();
        state.save().unwrap();
        let artifact = state.lifecycle.installed_artifact_path(1);

        // A directory where the file should be: it exists but every read of
        // it fails, as a protected file does before first unlock.
        let state_path = tmp.path().join(STATE_FILE_NAME);
        let saved = std::fs::read(&state_path).unwrap();
        std::fs::remove_file(&state_path).unwrap();
        std::fs::create_dir(&state_path).unwrap();

        let result = UpdaterState::load_or_new_on_error(
            tmp.path(),
            &tmp.path().join("downloads"),
            "1.0.0+1",
            None,
            PatchVerificationMode::default(),
        );
        assert!(result.is_err());
        assert!(artifact.exists(), "installed patch should survive");

        // Once the file reads again, the patch is still the one to boot.
        std::fs::remove_dir(&state_path).unwrap();
        std::fs::write(&state_path, saved).unwrap();
        let mut reloaded = load(&tmp, "1.0.0+1");
        assert_eq!(reloaded.client_id(), state.client_id());
        assert_eq!(reloaded.next_boot_patch().map(|p| p.number), Some(1));
    }

    #[test]
    fn read_failure_is_not_a_missing_or_corrupt_file() {
        use crate::file_errors::{FileOperation, IoResultExt};
        use std::io::{Error, ErrorKind};
        let path = Path::new("state.json");
        let denied: std::io::Result<()> = Err(Error::new(ErrorKind::PermissionDenied, "denied"));
        let denied = denied.with_file_context(FileOperation::ReadFile, path);
        assert!(is_read_failure(&denied.unwrap_err()));

        let missing: std::io::Result<()> = Err(Error::new(ErrorKind::NotFound, "missing"));
        let missing = missing.with_file_context(FileOperation::ReadFile, path);
        assert!(!is_read_failure(&missing.unwrap_err()));

        let corrupt = serde_json::from_str::<SerializedState>("garbage").unwrap_err();
        assert!(!is_read_failure(&anyhow::Error::new(corrupt)));
    }

    #[test]
    fn installing_replaces_unbooted_predecessor() {
        // Ports
        // `patch_manager.rs::next_boot_patch_tests::adding_patch_deletes_unbooted_patch_not_last_booted`.
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install_fake_patch_into(&mut state, 1).unwrap();
        install_fake_patch_into(&mut state, 2).unwrap();
        assert_eq!(state.next_boot_patch().map(|p| p.number), Some(2));
        assert!(!state.lifecycle.installed_artifact_path(1).exists());
    }

    #[test]
    fn boot_lifecycle_tracks_state() {
        // Ports
        // `patch_manager.rs::last_successfully_booted_patch_tests::returns_value_from_patches_state`
        // and the happy path of
        // `patch_manager.rs::record_boot_success_for_patch_tests::succeeds_when_provided_next_boot_patch_number`.
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install_fake_patch_into(&mut state, 1).unwrap();
        state.record_boot_start_for_patch(1).unwrap();
        assert_eq!(state.currently_booting_patch().map(|p| p.number), Some(1));
        state.record_boot_success().unwrap();
        assert!(state.currently_booting_patch().is_none());
        assert_eq!(
            state.last_successfully_booted_patch().map(|p| p.number),
            Some(1)
        );
    }

    #[test]
    fn record_boot_failure_marks_bad_and_clears_next_boot() {
        // Ports
        // `patch_manager.rs::next_boot_patch_tests::returns_none_patch_if_first_patch_failed_to_boot`
        // and
        // `patch_manager.rs::record_boot_failure_for_patch_tests::deletes_failed_patch_artifacts`.
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install_fake_patch_into(&mut state, 1).unwrap();
        state.record_boot_start_for_patch(1).unwrap();
        state.record_boot_failure_for_patch(1).unwrap();
        assert!(state.is_known_bad_patch(1));
        assert!(state.next_boot_patch().is_none());
    }

    #[test]
    fn record_boot_failure_works_without_active_boot() {
        // Matches the prior PatchManager semantics: the call doesn't
        // require currently_booting_patch to be set; it just marks the
        // patch bad and recomputes pointers.
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install_fake_patch_into(&mut state, 1).unwrap();
        state.record_boot_failure_for_patch(1).unwrap();
        assert!(state.is_known_bad_patch(1));
        assert!(state.next_boot_patch().is_none());
    }

    #[test]
    fn uninstall_patch_clears_artifacts_and_recomputes_pointers() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install_fake_patch_into(&mut state, 1).unwrap();
        assert_eq!(state.next_boot_patch().map(|p| p.number), Some(1));
        state.uninstall_patch(1).unwrap();
        assert!(state.next_boot_patch().is_none());
        assert!(!state.lifecycle.installed_artifact_path(1).exists());
    }

    #[test]
    fn is_known_bad_patch_after_mark_bad() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        install_fake_patch_into(&mut state, 1).unwrap();
        state
            .lifecycle
            .mark_bad(1, BadReason::InstallHashMismatch)
            .unwrap();
        assert!(state.is_known_bad_patch(1));
    }

    const WRITER_DIR_ENV: &str = "SHOREBIRD_TEST_STATE_WRITER_DIR";
    const WRITER_TAG_ENV: &str = "SHOREBIRD_TEST_STATE_WRITER_TAG";
    const WRITES_PER_PROCESS: usize = 20;

    /// The body of each process `concurrent_processes_lose_no_events`
    /// spawns. Run on its own, it returns at once.
    #[test]
    fn state_writer_process() {
        let Ok(dir) = std::env::var(WRITER_DIR_ENV) else {
            return;
        };
        let tag = std::env::var(WRITER_TAG_ENV).unwrap();
        let dir = PathBuf::from(dir);
        for i in 0..WRITES_PER_PROCESS {
            // What `with_mut_state` does: lock, load, mutate, save. With no
            // bound on the wait, so the result doesn't depend on timing: the
            // two loops lock back to back, and a loaded machine can starve
            // one past the production timeout, which then goes on unlocked
            // by design (2 of 6 full-suite runs on an M-series Mac,
            // 2026-11-04).
            let _lock =
                crate::cache::StateLock::acquire_within(&dir, std::time::Duration::from_secs(600));
            let mut state = UpdaterState::load_or_new_on_error(
                &dir,
                &dir.join("downloads"),
                "1.0.0+1",
                None,
                PatchVerificationMode::default(),
            )
            .unwrap();
            let mut queued = event(i);
            queued.event_id = Some(format!("{tag}-{i}"));
            state.queue_event(queued).unwrap();
        }
    }

    #[test]
    fn concurrent_processes_lose_no_events() {
        // Two processes (as with an Android `android:process` service)
        // queueing events into one cache dir: each read-modify-write must
        // see the other's, and the file must stay parseable throughout.
        const { assert!(2 * WRITES_PER_PROCESS <= MAX_QUEUED_EVENTS) };
        let tmp = TempDir::new().unwrap();
        let exe = std::env::current_exe().unwrap();
        let writers: Vec<_> = ["a", "b"]
            .iter()
            .map(|tag| {
                std::process::Command::new(&exe)
                    .args([
                        "--exact",
                        "cache::updater_state::tests::state_writer_process",
                        "--test-threads=1",
                    ])
                    .env(WRITER_DIR_ENV, tmp.path())
                    .env(WRITER_TAG_ENV, tag)
                    .stdout(std::process::Stdio::null())
                    .spawn()
                    .unwrap()
            })
            .collect();
        for mut writer in writers {
            assert!(writer.wait().unwrap().success());
        }

        let state = load(&tmp, "1.0.0+1");
        let mut ids: Vec<String> = state
            .copy_events(MAX_QUEUED_EVENTS)
            .into_iter()
            .map(|e| e.event_id.unwrap())
            .collect();
        ids.sort();
        let mut expected: Vec<String> = ["a", "b"]
            .iter()
            .flat_map(|tag| (0..WRITES_PER_PROCESS).map(move |i| format!("{tag}-{i}")))
            .collect();
        expected.sort();
        assert_eq!(ids, expected);
    }

    #[test]
    fn schema_defaults_preserve_client_id_when_fields_missing() {
        let tmp = TempDir::new().unwrap();
        let existing_id = uuid::Uuid::new_v4().to_string();
        std::fs::write(
            tmp.path().join(STATE_FILE_NAME),
            format!(r#"{{"client_id": "{existing_id}", "release_version": "1.0.0+1"}}"#),
        )
        .unwrap();

        let mut reloaded = load(&tmp, "1.0.0+1");
        assert_eq!(reloaded.client_id(), existing_id);
        assert!(reloaded.take_regenerated_reason().is_none());
    }

    #[test]
    fn unknown_event_type_in_queue_is_dropped_without_losing_client_id() {
        let tmp = TempDir::new().unwrap();
        let mut original = load(&tmp, "1.0.0+1");
        let existing_id = original.client_id();
        original.queue_event(event(1)).unwrap();
        install_fake_patch_into(&mut original, 1).unwrap();
        original.save().unwrap();

        let state_path = tmp.path().join(STATE_FILE_NAME);
        let mut raw: serde_json::Value =
            serde_json::from_slice(&std::fs::read(&state_path).unwrap()).unwrap();
        let mut unknown = raw["queued_events"][0].clone();
        unknown["type"] = serde_json::Value::String("__future_event__".to_string());
        raw["queued_events"].as_array_mut().unwrap().push(unknown);
        std::fs::write(&state_path, serde_json::to_vec(&raw).unwrap()).unwrap();

        let mut reloaded = load(&tmp, "1.0.0+1");
        assert_eq!(reloaded.client_id(), existing_id);
        assert_eq!(reloaded.copy_events(10), vec![event(1)]);
        assert_eq!(reloaded.next_boot_patch().map(|p| p.number), Some(1));
        assert!(reloaded.take_regenerated_reason().is_none());
    }

    #[test]
    fn partial_parse_failure_recovers_client_id_without_regeneration_reason() {
        let tmp = TempDir::new().unwrap();
        let existing_id = uuid::Uuid::new_v4().to_string();
        // `queued_events` is not an array, so `SerializedState` deserialization
        // fails, but `client_id` is still readable from the JSON object.
        std::fs::write(
            tmp.path().join(STATE_FILE_NAME),
            format!(
                r#"{{"client_id": "{existing_id}", "release_version": "1.0.0+1", "queued_events": "corrupt"}}"#
            ),
        )
        .unwrap();

        let mut reloaded = load(&tmp, "1.0.0+1");
        assert_eq!(reloaded.client_id(), existing_id);
        assert!(reloaded.take_regenerated_reason().is_none());
    }

    #[test]
    fn missing_state_file_generates_client_id_without_regeneration_reason() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        assert!(is_valid_client_id(&state.client_id()));
        assert!(state.take_regenerated_reason().is_none());
    }

    #[test]
    fn corrupt_state_file_sets_regeneration_reason() {
        let tmp = TempDir::new().unwrap();
        let original = load(&tmp, "1.0.0+1");
        std::fs::write(tmp.path().join(STATE_FILE_NAME), "not json").unwrap();

        let mut reloaded = load(&tmp, "1.0.0+1");
        assert_ne!(reloaded.client_id(), original.client_id());
        assert_eq!(reloaded.take_regenerated_reason(), Some("corrupt_state"));
        assert!(reloaded.take_regenerated_reason().is_none());
    }

    #[test]
    fn invalid_client_id_is_replaced_and_sets_regeneration_reason() {
        let tmp = TempDir::new().unwrap();
        let nul_id = "\0".repeat(36);
        let json = serde_json::json!({
            "client_id": nul_id,
            "release_version": "1.0.0+1",
            "queued_events": [],
        });
        std::fs::write(
            tmp.path().join(STATE_FILE_NAME),
            serde_json::to_vec(&json).unwrap(),
        )
        .unwrap();

        let mut reloaded = load(&tmp, "1.0.0+1");
        assert!(is_valid_client_id(&reloaded.client_id()));
        assert_eq!(
            reloaded.take_regenerated_reason(),
            Some("invalid_client_id")
        );
    }

    #[test]
    fn crash_reporting_enabled_defaults_false_persists_and_survives_release_change() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");
        assert!(!state.crash_reporting_enabled());

        state.set_crash_reporting_enabled(true).unwrap();
        assert!(state.crash_reporting_enabled());

        let reloaded = load(&tmp, "1.0.0+1");
        assert!(reloaded.crash_reporting_enabled());

        let next_release = load(&tmp, "1.0.0+2");
        assert!(next_release.crash_reporting_enabled());
    }

    #[test]
    fn reported_crash_hashes_deduplicates_bounds_and_clears_on_release_change() {
        let tmp = TempDir::new().unwrap();
        let mut state = load(&tmp, "1.0.0+1");

        let first = format!("{:064x}", 1);
        assert!(!state.has_reported_crash(&first));
        state.mark_crash_report_sent(&first).unwrap();
        assert!(state.has_reported_crash(&first));

        // Fill past MAX_REPORTED_CRASH_HASHES and verify oldest is evicted.
        for i in 2..=(MAX_REPORTED_CRASH_HASHES + 5) {
            state.mark_crash_report_sent(&format!("{i:064x}")).unwrap();
        }
        let reloaded = load(&tmp, "1.0.0+1");
        assert!(!reloaded.has_reported_crash(&first));
        assert!(reloaded.has_reported_crash(&format!("{:064x}", MAX_REPORTED_CRASH_HASHES + 5)));

        // Release change clears per-release dedup hashes and wipes pending_crash.bin.
        std::fs::write(tmp.path().join(PENDING_CRASH_FILE_NAME), b"stale").unwrap();
        let next_release = load(&tmp, "1.0.0+2");
        assert!(
            !next_release.has_reported_crash(&format!("{:064x}", MAX_REPORTED_CRASH_HASHES + 5))
        );
        assert!(!tmp.path().join(PENDING_CRASH_FILE_NAME).exists());
    }
}
