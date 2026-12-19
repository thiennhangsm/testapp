//! VBTool-style Hide file I/O over RSD/AFC (same CDTunnel stack as MobileBackup2 restore — not PC virlife).

use std::ffi::CStr;
use std::os::raw::c_char;
use std::path::Path;
use std::sync::Mutex;

use idevice::afc::opcode::AfcFopenMode;
use idevice::afc::AfcClient;

use crate::{
    format_idevice_error, lockdown_loopback_hosts, rp_rsd_host_candidates, set_last_error,
    verify_lockdown_start_session, ACTIVE_PAIRING, ACTIVE_RP_PAIRING, RUNTIME,
};

struct HideAfcSession {
    _handle: idevice::tcp::handle::AdapterHandle,
    _handshake: idevice::rsd::RsdHandshake,
    client: AfcClient,
}

static HIDE_AFC: Mutex<Option<HideAfcSession>> = Mutex::new(None);

fn store_session(handle: idevice::tcp::handle::AdapterHandle, handshake: idevice::rsd::RsdHandshake, client: AfcClient) {
    if let Ok(mut g) = HIDE_AFC.lock() {
        *g = Some(HideAfcSession {
            _handle: handle,
            _handshake: handshake,
            client,
        });
    }
}

pub(crate) fn afc_session_end() {
    if let Ok(mut g) = HIDE_AFC.lock() {
        *g = None;
    }
}

pub(crate) async fn afc_session_begin() -> Result<(), String> {
    afc_session_end();
    let lockdown_pairing = ACTIVE_PAIRING.read().ok().and_then(|g| g.clone());
    let rp_pairing = ACTIVE_RP_PAIRING
        .read()
        .ok()
        .and_then(|g| g.clone())
        .ok_or_else(|| "No pairing file loaded — run minimuxer_start / pair with host first".to_string())?;

    let hosts = lockdown_loopback_hosts();
    let lockdown_session_ok = match &lockdown_pairing {
        Some(ld) => verify_lockdown_start_session(ld).await,
        None => false,
    };

    let rsd_hosts = rp_rsd_host_candidates();
    match crate::rppairing::open_rsd_afc_hosts(&rsd_hosts, &rp_pairing).await {
        Ok((handle, handshake, client)) => {
            store_session(handle, handshake, client);
            return Ok(());
        }
        Err(direct_err) => {
            if lockdown_session_ok {
                if let Some(ref lockdown) = lockdown_pairing {
                    match crate::rppairing::open_rsd_afc_via_lockdown_control_hosts(
                        &hosts, lockdown, &rp_pairing,
                    )
                    .await
                    {
                        Ok((handle, handshake, client)) => {
                            store_session(handle, handshake, client);
                            return Ok(());
                        }
                        Err(lockdown_path_err) => {
                            return Err(format!(
                                "AFC RSD direct ({}) and lockdown RP ({}) both failed",
                                format_idevice_error(&direct_err),
                                format_idevice_error(&lockdown_path_err)
                            ));
                        }
                    }
                }
            }
            return Err(format_idevice_error(&direct_err));
        }
    }
}

async fn ensure_parent_dir(client: &mut AfcClient, path: &str) {
    if let Some(parent) = Path::new(path).parent() {
        let p = parent.to_string_lossy();
        if !p.is_empty() && p != "/" {
            let _ = client.mk_dir(p.as_ref()).await;
        }
    }
}

pub(crate) async fn afc_write_bytes(path: &str, bytes: &[u8]) -> Result<(), String> {
    let mut guard = HIDE_AFC
        .lock()
        .map_err(|_| "AFC session mutex poisoned".to_string())?;
    let session = guard
        .as_mut()
        .ok_or_else(|| "Device AFC session not open".to_string())?;
    ensure_parent_dir(&mut session.client, path).await;
    let mut file = session
        .client
        .open(path, AfcFopenMode::Wr)
        .await
        .map_err(|e| format_idevice_error(&e))?;
    file.write_entire(bytes)
        .await
        .map_err(|e| format_idevice_error(&e))?;
    file.close()
        .await
        .map_err(|e| format_idevice_error(&e))?;
    Ok(())
}

pub(crate) async fn afc_remove_file(path: &str) -> Result<(), String> {
    let mut guard = HIDE_AFC
        .lock()
        .map_err(|_| "AFC session mutex poisoned".to_string())?;
    let session = guard
        .as_mut()
        .ok_or_else(|| "Device AFC session not open".to_string())?;
    session
        .client
        .remove(path)
        .await
        .map_err(|e| format_idevice_error(&e))?;
    Ok(())
}

/// Keeps AFC C exports in the `staticlib` archive (rust-cache / unused-code elimination).
pub(crate) fn touch_exports() {
    let _ = (
        vtool_device_afc_session_begin as *const (),
        vtool_device_afc_session_end as *const (),
        vtool_device_afc_write_file as *const (),
        vtool_device_afc_remove_path as *const (),
    );
}

#[no_mangle]
pub extern "C" fn vtool_device_afc_session_begin() -> i32 {
    match RUNTIME.block_on(afc_session_begin()) {
        Ok(()) => {
            set_last_error("");
            0
        }
        Err(e) => {
            set_last_error(e);
            1
        }
    }
}

#[no_mangle]
pub extern "C" fn vtool_device_afc_session_end() {
    afc_session_end();
}

#[no_mangle]
pub extern "C" fn vtool_device_afc_write_file(
    path: *const c_char,
    bytes: *const u8,
    len: u32,
) -> i32 {
    if path.is_null() || (len > 0 && bytes.is_null()) {
        set_last_error("vtool_device_afc_write_file: null argument");
        return 1;
    }
    let path_str = match unsafe { CStr::from_ptr(path) }.to_str() {
        Ok(s) => s,
        Err(e) => {
            set_last_error(format!("afc path utf8: {e}"));
            return 2;
        }
    };
    let payload = if len == 0 {
        &[][..]
    } else {
        unsafe { std::slice::from_raw_parts(bytes, len as usize) }
    };
    match RUNTIME.block_on(afc_write_bytes(path_str, payload)) {
        Ok(()) => {
            set_last_error("");
            0
        }
        Err(e) => {
            set_last_error(e);
            3
        }
    }
}

#[no_mangle]
pub extern "C" fn vtool_device_afc_remove_path(path: *const c_char) -> i32 {
    if path.is_null() {
        set_last_error("vtool_device_afc_remove_path: null path");
        return 1;
    }
    let path_str = match unsafe { CStr::from_ptr(path) }.to_str() {
        Ok(s) => s,
        Err(e) => {
            set_last_error(format!("afc path utf8: {e}"));
            return 2;
        }
    };
    match RUNTIME.block_on(afc_remove_file(path_str)) {
        Ok(()) => {
            set_last_error("");
            0
        }
        Err(e) => {
            set_last_error(e);
            3
        }
    }
}