//! Native BlueZ Pairing Agent (`org.bluez.Agent1`) on System D-Bus.
//!
//! Exports `/org/quickshellua/BluezAgent` via `zbus`, registers with `org.bluez.AgentManager1`
//! as `KeyboardDisplay`, forwards pairing prompts (`RequestConfirmation`, `RequestPasskey`,
//! `RequestPinCode`, `RequestAuthorization`) to QuickShell, and awaits the user's reply
//! (with a 45-second timeout and `Cancel` support).

use serde::Serialize;
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{mpsc, Arc, Mutex};
use std::thread;
use std::time::Duration;
use zbus::blocking::Connection;
use zbus::zvariant::ObjectPath;

pub const AGENT_PATH: &str = "/org/quickshellua/BluezAgent";
const PAIR_TIMEOUT: Duration = Duration::from_secs(45);

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PairRequestEvent {
    pub request_id: String,
    pub kind: String,
    pub device: String,
    pub address: String,
    pub name: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub passkey: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pin: Option<String>,
}

#[derive(Debug, Clone)]
pub struct PairReply {
    pub accept: bool,
    pub pin: Option<String>,
    pub passkey: Option<u32>,
}

type EmitReqFn = Arc<dyn Fn(PairRequestEvent) + Send + Sync>;
type EmitCancelFn = Arc<dyn Fn(String) + Send + Sync>;

#[derive(Clone)]
pub struct BtAgentHub {
    pending: Arc<Mutex<HashMap<String, mpsc::Sender<PairReply>>>>,
    next_id: Arc<AtomicU64>,
    emit_req: EmitReqFn,
    emit_cancel: EmitCancelFn,
}

impl BtAgentHub {
    pub fn new(emit_req: EmitReqFn, emit_cancel: EmitCancelFn) -> Self {
        Self {
            pending: Arc::new(Mutex::new(HashMap::new())),
            next_id: Arc::new(AtomicU64::new(1)),
            emit_req,
            emit_cancel,
        }
    }

    pub fn reply(&self, request_id: &str, reply: PairReply) -> Result<(), String> {
        let sender = self
            .pending
            .lock()
            .ok()
            .and_then(|mut map| map.remove(request_id));
        match sender {
            Some(tx) => {
                let _ = tx.send(reply);
                Ok(())
            }
            None => Err(format!("no pending pairing request '{request_id}'")),
        }
    }

    fn cancel_all(&self) {
        let drained: Vec<(String, mpsc::Sender<PairReply>)> = match self.pending.lock() {
            Ok(mut map) => map.drain().collect(),
            Err(_) => Vec::new(),
        };
        for (req_id, tx) in drained {
            let _ = tx.send(PairReply {
                accept: false,
                pin: None,
                passkey: None,
            });
            (self.emit_cancel)(req_id);
        }
    }

    fn ask(
        &self,
        conn: &Connection,
        kind: &str,
        device: &ObjectPath<'_>,
        passkey: Option<String>,
        pin: Option<String>,
    ) -> Result<PairReply, zbus::fdo::Error> {
        let id_num = self.next_id.fetch_add(1, Ordering::SeqCst);
        let req_id = format!("bt-pair-{id_num}");
        let (tx, rx) = mpsc::channel::<PairReply>();
        if let Ok(mut map) = self.pending.lock() {
            map.insert(req_id.clone(), tx);
        }

        let (address, name) = lookup_device_info(conn, device.as_str());
        (self.emit_req)(PairRequestEvent {
            request_id: req_id.clone(),
            kind: kind.to_string(),
            device: device.as_str().to_string(),
            address,
            name,
            passkey,
            pin,
        });

        let outcome = rx.recv_timeout(PAIR_TIMEOUT);
        if let Ok(mut map) = self.pending.lock() {
            map.remove(&req_id);
        }

        match outcome {
            Ok(rep) if rep.accept => Ok(rep),
            Ok(_) => Err(zbus::fdo::Error::Failed("org.bluez.Error.Rejected".to_string())),
            Err(_) => {
                (self.emit_cancel)(req_id);
                Err(zbus::fdo::Error::Failed("org.bluez.Error.Canceled".to_string()))
            }
        }
    }
}

fn lookup_device_info(conn: &Connection, dev_path: &str) -> (String, String) {
    let mut addr = String::new();
    let mut name = String::new();
    if let Ok(reply) = conn.call_method(
        Some("org.bluez"),
        dev_path,
        Some("org.freedesktop.DBus.Properties"),
        "GetAll",
        &("org.bluez.Device1",),
    ) {
        if let Ok(props) = reply.body().deserialize::<HashMap<String, zbus::zvariant::OwnedValue>>()
        {
            if let Some(v) = props.get("Address") {
                if let Ok(s) = <&str>::try_from(v) {
                    addr = s.to_string();
                }
            }
            if let Some(v) = props.get("Alias").or_else(|| props.get("Name")) {
                if let Ok(s) = <&str>::try_from(v) {
                    name = s.to_string();
                }
            }
        }
    }
    if addr.is_empty() {
        if let Some(tail) = dev_path.rsplit("/dev_").next() {
            addr = tail.replace('_', ":");
        }
    }
    if name.is_empty() {
        name = addr.clone();
    }
    (addr, name)
}

struct BluezAgent {
    hub: BtAgentHub,
    conn: Connection,
}

#[zbus::interface(name = "org.bluez.Agent1")]
impl BluezAgent {
    fn release(&self) {
        self.hub.cancel_all();
    }

    fn cancel(&self) {
        self.hub.cancel_all();
    }

    fn request_pin_code(&self, device: ObjectPath<'_>) -> zbus::fdo::Result<String> {
        let rep = self.hub.ask(&self.conn, "pin", &device, None, None)?;
        Ok(rep.pin.unwrap_or_else(|| "0000".to_string()))
    }

    fn display_pin_code(&self, device: ObjectPath<'_>, pincode: &str) -> zbus::fdo::Result<()> {
        let (address, name) = lookup_device_info(&self.conn, device.as_str());
        (self.hub.emit_req)(PairRequestEvent {
            request_id: format!("bt-disp-{}", self.hub.next_id.fetch_add(1, Ordering::SeqCst)),
            kind: "displayPin".to_string(),
            device: device.as_str().to_string(),
            address,
            name,
            passkey: None,
            pin: Some(pincode.to_string()),
        });
        Ok(())
    }

    fn request_passkey(&self, device: ObjectPath<'_>) -> zbus::fdo::Result<u32> {
        let rep = self.hub.ask(&self.conn, "passkey", &device, None, None)?;
        Ok(rep.passkey.unwrap_or(0))
    }

    fn display_passkey(
        &self,
        device: ObjectPath<'_>,
        passkey: u32,
        _entered: u16,
    ) -> zbus::fdo::Result<()> {
        let (address, name) = lookup_device_info(&self.conn, device.as_str());
        (self.hub.emit_req)(PairRequestEvent {
            request_id: format!("bt-disp-{}", self.hub.next_id.fetch_add(1, Ordering::SeqCst)),
            kind: "displayPasskey".to_string(),
            device: device.as_str().to_string(),
            address,
            name,
            passkey: Some(format!("{passkey:06}")),
            pin: None,
        });
        Ok(())
    }

    fn request_confirmation(
        &self,
        device: ObjectPath<'_>,
        passkey: u32,
    ) -> zbus::fdo::Result<()> {
        let _ = self.hub.ask(
            &self.conn,
            "confirm",
            &device,
            Some(format!("{passkey:06}")),
            None,
        )?;
        Ok(())
    }

    fn request_authorization(&self, device: ObjectPath<'_>) -> zbus::fdo::Result<()> {
        let _ = self.hub.ask(&self.conn, "authorize", &device, None, None)?;
        Ok(())
    }

    fn authorize_service(
        &self,
        device: ObjectPath<'_>,
        _uuid: &str,
    ) -> zbus::fdo::Result<()> {
        let _ = self.hub.ask(&self.conn, "authorize", &device, None, None)?;
        Ok(())
    }
}

/// Spawn the BlueZ `Agent1` D-Bus object on a dedicated background thread and register it
/// with `org.bluez.AgentManager1`. Returns a handle for delivering UI replies.
pub fn start(emit_req: EmitReqFn, emit_cancel: EmitCancelFn) -> BtAgentHub {
    let hub = BtAgentHub::new(emit_req, emit_cancel);
    let hub_bg = hub.clone();

    thread::Builder::new()
        .name("qsua-bt-agent".to_string())
        .spawn(move || {
            let Ok(conn) = Connection::system() else {
                return;
            };
            let agent = BluezAgent {
                hub: hub_bg,
                conn: conn.clone(),
            };
            if conn.object_server().at(AGENT_PATH, agent).is_err() {
                return;
            }
            let path = ObjectPath::from_static_str_unchecked(AGENT_PATH);
            let _ = conn.call_method(
                Some("org.bluez"),
                "/org/bluez",
                Some("org.bluez.AgentManager1"),
                "RegisterAgent",
                &(&path, "KeyboardDisplay"),
            );
            let _ = conn.call_method(
                Some("org.bluez"),
                "/org/bluez",
                Some("org.bluez.AgentManager1"),
                "RequestDefaultAgent",
                &(&path,),
            );
            // Keep the connection & object server alive for the lifetime of ctrl-d
            loop {
                thread::sleep(Duration::from_secs(3600));
            }
        })
        .ok();

    hub
}
