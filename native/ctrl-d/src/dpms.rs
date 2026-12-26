//! Native Wayland DPMS control via `zwlr-output-power-management-v1` (MIT `wayland-protocols-wlr`).

use serde::Serialize;
use wayland_client::protocol::{wl_output, wl_registry};
use wayland_client::{Connection, Dispatch, QueueHandle, WEnum};
use wayland_protocols::xdg::xdg_output::zv1::client::{zxdg_output_manager_v1, zxdg_output_v1};
use wayland_protocols_wlr::output_power_management::v1::client::{
    zwlr_output_power_manager_v1, zwlr_output_power_v1,
};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DpmsOutputState {
    pub name: String,
    pub on: bool,
}

#[derive(Debug, Clone, Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct DpmsState {
    pub available: bool,
    pub outputs: Vec<DpmsOutputState>,
}

struct OutputSlot {
    wl: wl_output::WlOutput,
    name: String,
    power: Option<zwlr_output_power_v1::ZwlrOutputPowerV1>,
    on: bool,
}

struct DpmsWlState {
    power_mgr: Option<zwlr_output_power_manager_v1::ZwlrOutputPowerManagerV1>,
    xdg_mgr: Option<zxdg_output_manager_v1::ZxdgOutputManagerV1>,
    outputs: Vec<OutputSlot>,
}

impl Dispatch<wl_registry::WlRegistry, ()> for DpmsWlState {
    fn event(
        state: &mut Self,
        registry: &wl_registry::WlRegistry,
        event: wl_registry::Event,
        _: &(),
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        if let wl_registry::Event::Global {
            name,
            interface,
            version,
        } = event
        {
            match interface.as_str() {
                "zwlr_output_power_manager_v1" => {
                    state.power_mgr = Some(registry.bind(name, version.min(1), qh, ()));
                }
                "zxdg_output_manager_v1" => {
                    state.xdg_mgr = Some(registry.bind(name, version.min(3), qh, ()));
                }
                "wl_output" => {
                    let idx = state.outputs.len();
                    let wl = registry.bind(name, version.min(4), qh, idx);
                    state.outputs.push(OutputSlot {
                        wl,
                        name: format!("output-{idx}"),
                        power: None,
                        on: true,
                    });
                }
                _ => {}
            }
        }
    }
}

impl Dispatch<wl_output::WlOutput, usize> for DpmsWlState {
    fn event(
        state: &mut Self,
        _: &wl_output::WlOutput,
        event: wl_output::Event,
        idx: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let wl_output::Event::Name { name } = event {
            if let Some(slot) = state.outputs.get_mut(*idx) {
                slot.name = name;
            }
        }
    }
}

impl Dispatch<zxdg_output_manager_v1::ZxdgOutputManagerV1, ()> for DpmsWlState {
    fn event(
        _: &mut Self,
        _: &zxdg_output_manager_v1::ZxdgOutputManagerV1,
        _: zxdg_output_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<zxdg_output_v1::ZxdgOutputV1, usize> for DpmsWlState {
    fn event(
        state: &mut Self,
        _: &zxdg_output_v1::ZxdgOutputV1,
        event: zxdg_output_v1::Event,
        idx: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let zxdg_output_v1::Event::Name { name } = event {
            if let Some(slot) = state.outputs.get_mut(*idx) {
                slot.name = name;
            }
        }
    }
}

impl Dispatch<zwlr_output_power_manager_v1::ZwlrOutputPowerManagerV1, ()> for DpmsWlState {
    fn event(
        _: &mut Self,
        _: &zwlr_output_power_manager_v1::ZwlrOutputPowerManagerV1,
        _: zwlr_output_power_manager_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<zwlr_output_power_v1::ZwlrOutputPowerV1, usize> for DpmsWlState {
    fn event(
        state: &mut Self,
        _: &zwlr_output_power_v1::ZwlrOutputPowerV1,
        event: zwlr_output_power_v1::Event,
        idx: &usize,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let zwlr_output_power_v1::Event::Mode { mode } = event {
            if let Some(slot) = state.outputs.get_mut(*idx) {
                slot.on = matches!(mode, WEnum::Value(zwlr_output_power_v1::Mode::On));
            }
        }
    }
}

fn run_dpms(target: Option<(bool, Option<&str>)>) -> Result<DpmsState, String> {
    let conn = Connection::connect_to_env().map_err(|e| format!("wayland connect: {e}"))?;
    let display = conn.display();
    let mut queue = conn.new_event_queue::<DpmsWlState>();
    let qh = queue.handle();
    let _registry = display.get_registry(&qh, ());

    let mut state = DpmsWlState {
        power_mgr: None,
        xdg_mgr: None,
        outputs: Vec::new(),
    };
    queue
        .roundtrip(&mut state)
        .map_err(|e| format!("wayland roundtrip: {e}"))?;

    let Some(mgr) = state.power_mgr.clone() else {
        return Ok(DpmsState {
            available: false,
            outputs: Vec::new(),
        });
    };

    let mut xdg_handles = Vec::new();
    for (idx, slot) in state.outputs.iter_mut().enumerate() {
        if let Some(xm) = state.xdg_mgr.as_ref() {
            xdg_handles.push(xm.get_xdg_output(&slot.wl, &qh, idx));
        }
        slot.power = Some(mgr.get_output_power(&slot.wl, &qh, idx));
    }
    queue
        .roundtrip(&mut state)
        .map_err(|e| format!("wayland roundtrip power: {e}"))?;

    if let Some((on, filter_name)) = target {
        let mode = if on {
            zwlr_output_power_v1::Mode::On
        } else {
            zwlr_output_power_v1::Mode::Off
        };
        let mut matched = false;
        for slot in &mut state.outputs {
            if let Some(f) = filter_name {
                if !f.is_empty() && slot.name != f {
                    continue;
                }
            }
            if let Some(p) = slot.power.as_ref() {
                p.set_mode(mode);
                slot.on = on;
                matched = true;
            }
        }
        if !matched && filter_name.is_some() {
            return Err("specified output not found".to_string());
        }
        let _ = conn.flush();
        let _ = queue.roundtrip(&mut state);
    }

    for h in xdg_handles {
        h.destroy();
    }
    for slot in &state.outputs {
        if let Some(p) = slot.power.as_ref() {
            p.destroy();
        }
    }
    mgr.destroy();
    let _ = conn.flush();

    Ok(DpmsState {
        available: true,
        outputs: state
            .outputs
            .into_iter()
            .map(|s| DpmsOutputState {
                name: s.name,
                on: s.on,
            })
            .collect(),
    })
}

pub fn get_status() -> DpmsState {
    run_dpms(None).unwrap_or_default()
}

pub fn set_dpms(on: bool, output: Option<&str>) -> Result<DpmsState, String> {
    run_dpms(Some((on, output)))
}
