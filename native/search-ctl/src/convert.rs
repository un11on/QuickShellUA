//! Fast number base, physical unit, and cached currency converter.

use crate::calc::format_number;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const RATES_TTL_SECS: u64 = 12 * 3600;
const RATES_URL: &str = "https://open.er-api.com/v6/latest/USD";

#[derive(Debug, Clone)]
pub struct ConvertResult {
    pub title: String,
    pub subtitle: String,
    pub copy_value: String,
    pub icon: &'static str,
}

#[derive(Debug, Serialize, Deserialize)]
struct RatesCache {
    fetched_at: u64,
    rates: HashMap<String, f64>,
}

fn rates_cache_path() -> PathBuf {
    if let Ok(xdg) = std::env::var("XDG_CACHE_HOME") {
        if !xdg.trim().is_empty() {
            return PathBuf::from(xdg).join("qsua/rates.json");
        }
    }
    if let Ok(home) = std::env::var("HOME") {
        return PathBuf::from(home).join(".cache/qsua/rates.json");
    }
    PathBuf::from("/tmp/qsua-rates.json")
}

fn now_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn load_rates() -> Option<HashMap<String, f64>> {
    let path = rates_cache_path();
    let now = now_secs();
    let cached = fs::read_to_string(&path)
        .ok()
        .and_then(|s| serde_json::from_str::<RatesCache>(&s).ok());

    if let Some(ref c) = cached {
        if now.saturating_sub(c.fetched_at) < RATES_TTL_SECS && !c.rates.is_empty() {
            return Some(c.rates.clone());
        }
    }

    // Fetch fresh rates (3s timeout); silently fall back to stale cache if offline
    if let Some(fresh) = fetch_rates_online() {
        if let Some(parent) = path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let cache = RatesCache {
            fetched_at: now,
            rates: fresh.clone(),
        };
        if let Ok(json) = serde_json::to_vec(&cache) {
            let tmp = path.with_extension("tmp");
            if fs::write(&tmp, &json).is_ok() {
                let _ = fs::rename(&tmp, &path);
            }
        }
        return Some(fresh);
    }

    cached.map(|c| c.rates)
}

fn fetch_rates_online() -> Option<HashMap<String, f64>> {
    let agent = ureq::AgentBuilder::new()
        .timeout_connect(Duration::from_secs(2))
        .timeout_read(Duration::from_secs(3))
        .timeout(Duration::from_secs(3))
        .build();
    let resp = agent.get(RATES_URL).call().ok()?;
    let val: serde_json::Value = resp.into_json().ok()?;
    let obj = val.get("rates")?.as_object()?;
    let mut map = HashMap::with_capacity(obj.len());
    for (k, v) in obj {
        if let Some(f) = v.as_f64() {
            map.insert(k.to_ascii_uppercase(), f);
        }
    }
    if map.is_empty() {
        None
    } else {
        Some(map)
    }
}

fn parse_radix_int(raw: &str, explicit_base: Option<&str>) -> Option<i128> {
    let s = raw.trim().replace('_', "");
    let neg = s.starts_with('-');
    let body = s.trim_start_matches(['+', '-']);
    let val = if let Some(h) = body.strip_prefix("0x").or_else(|| body.strip_prefix("0X")) {
        i128::from_str_radix(h, 16).ok()?
    } else if let Some(b) = body.strip_prefix("0b").or_else(|| body.strip_prefix("0B")) {
        i128::from_str_radix(b, 2).ok()?
    } else if let Some(o) = body.strip_prefix("0o").or_else(|| body.strip_prefix("0O")) {
        i128::from_str_radix(o, 8).ok()?
    } else {
        match explicit_base {
            Some("hex") => i128::from_str_radix(body, 16).ok()?,
            Some("bin") => i128::from_str_radix(body, 2).ok()?,
            Some("oct") => i128::from_str_radix(body, 8).ok()?,
            _ => body.parse::<i128>().ok()?,
        }
    };
    Some(if neg { -val } else { val })
}

fn try_convert_base(lhs: &str, target: &str) -> Option<ConvertResult> {
    let tgt = target.trim().to_ascii_lowercase();
    if !matches!(tgt.as_str(), "hex" | "bin" | "oct" | "dec") {
        return None;
    }
    let parts: Vec<&str> = lhs.split_whitespace().collect();
    let (num_str, from_base) = match parts.as_slice() {
        [n] => (*n, None),
        [n, b] if matches!(b.to_ascii_lowercase().as_str(), "hex" | "bin" | "oct" | "dec") => {
            (*n, Some(b.to_ascii_lowercase()))
        }
        _ => return None,
    };
    let n = parse_radix_int(num_str, from_base.as_deref())?;
    let sign = if n < 0 { "-" } else { "" };
    let mag = n.unsigned_abs();
    let out = match tgt.as_str() {
        "hex" => format!("{sign}0x{mag:x}"),
        "bin" => format!("{sign}0b{mag:b}"),
        "oct" => format!("{sign}0o{mag:o}"),
        _ => format!("{n}"),
    };
    Some(ConvertResult {
        title: out.clone(),
        subtitle: format!("{} → {}", lhs.trim(), tgt.to_ascii_uppercase()),
        copy_value: out,
        icon: "󰘧",
    })
}

fn split_value_and_unit(lhs: &str) -> Option<(f64, String)> {
    let s = lhs.trim();
    if s.is_empty() {
        return None;
    }
    // Find end of leading number (allow leading sign, digits, dot)
    let bytes = s.as_bytes();
    let mut i = 0;
    if i < bytes.len() && matches!(bytes[i], b'+' | b'-') {
        i += 1;
    }
    let mut saw_digit = false;
    let mut saw_dot = false;
    while i < bytes.len() {
        let b = bytes[i];
        if b.is_ascii_digit() || b == b'_' {
            saw_digit = true;
            i += 1;
        } else if b == b'.' && !saw_dot {
            saw_dot = true;
            i += 1;
        } else {
            break;
        }
    }
    if !saw_digit {
        return None;
    }
    let num_raw: String = s[..i].chars().filter(|&c| c != '_').collect();
    let val: f64 = num_raw.parse().ok()?;
    let unit = s[i..].trim().to_string();
    if unit.is_empty() {
        None
    } else {
        Some((val, unit))
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum UnitFamily {
    Length,
    Mass,
    Data,
    Time,
    Speed,
}

fn unit_factor(u: &str) -> Option<(UnitFamily, f64, &'static str)> {
    match u.to_ascii_lowercase().as_str() {
        // Length -> meters
        "mm" => Some((UnitFamily::Length, 0.001, "mm")),
        "cm" => Some((UnitFamily::Length, 0.01, "cm")),
        "m" | "meter" | "meters" => Some((UnitFamily::Length, 1.0, "m")),
        "km" => Some((UnitFamily::Length, 1000.0, "km")),
        "in" | "inch" | "inches" => Some((UnitFamily::Length, 0.0254, "in")),
        "ft" | "foot" | "feet" => Some((UnitFamily::Length, 0.3048, "ft")),
        "yd" => Some((UnitFamily::Length, 0.9144, "yd")),
        "mi" | "mile" | "miles" => Some((UnitFamily::Length, 1609.344, "mi")),

        // Mass -> grams
        "mg" => Some((UnitFamily::Mass, 0.001, "mg")),
        "g" => Some((UnitFamily::Mass, 1.0, "g")),
        "kg" => Some((UnitFamily::Mass, 1000.0, "kg")),
        "t" | "ton" => Some((UnitFamily::Mass, 1_000_000.0, "t")),
        "oz" => Some((UnitFamily::Mass, 28.349_523_125, "oz")),
        "lb" | "lbs" => Some((UnitFamily::Mass, 453.592_37, "lb")),

        // Data -> bytes
        "b" | "byte" | "bytes" => Some((UnitFamily::Data, 1.0, "B")),
        "kb" => Some((UnitFamily::Data, 1e3, "KB")),
        "mb" => Some((UnitFamily::Data, 1e6, "MB")),
        "gb" => Some((UnitFamily::Data, 1e9, "GB")),
        "tb" => Some((UnitFamily::Data, 1e12, "TB")),
        "kib" => Some((UnitFamily::Data, 1024.0, "KiB")),
        "mib" => Some((UnitFamily::Data, 1024.0 * 1024.0, "MiB")),
        "gib" => Some((UnitFamily::Data, 1024.0 * 1024.0 * 1024.0, "GiB")),
        "tib" => Some((UnitFamily::Data, 1024.0 * 1024.0 * 1024.0 * 1024.0, "TiB")),

        // Time -> seconds
        "ms" => Some((UnitFamily::Time, 0.001, "ms")),
        "s" | "sec" | "secs" => Some((UnitFamily::Time, 1.0, "s")),
        "min" | "mins" => Some((UnitFamily::Time, 60.0, "min")),
        "h" | "hr" | "hrs" | "hour" | "hours" => Some((UnitFamily::Time, 3600.0, "h")),
        "d" | "day" | "days" => Some((UnitFamily::Time, 86400.0, "d")),
        "w" | "wk" | "week" | "weeks" => Some((UnitFamily::Time, 604800.0, "w")),

        // Speed -> m/s
        "m/s" | "mps" => Some((UnitFamily::Speed, 1.0, "m/s")),
        "kmh" | "km/h" | "kph" => Some((UnitFamily::Speed, 1.0 / 3.6, "km/h")),
        "mph" => Some((UnitFamily::Speed, 0.44704, "mph")),
        "kn" | "kt" | "knots" => Some((UnitFamily::Speed, 0.514444, "kn")),

        _ => None,
    }
}

fn is_temp_unit(u: &str) -> Option<&'static str> {
    match u.to_ascii_lowercase().trim_start_matches('°') {
        "c" | "celsius" => Some("°C"),
        "f" | "fahrenheit" => Some("°F"),
        "k" | "kelvin" => Some("K"),
        _ => None,
    }
}

fn try_convert_temp(val: f64, from: &str, to: &str) -> Option<ConvertResult> {
    let f = is_temp_unit(from)?;
    let t = is_temp_unit(to)?;
    let celsius = match f {
        "°C" => val,
        "°F" => (val - 32.0) * 5.0 / 9.0,
        "K" => val - 273.15,
        _ => return None,
    };
    let out = match t {
        "°C" => celsius,
        "°F" => celsius * 9.0 / 5.0 + 32.0,
        "K" => celsius + 273.15,
        _ => return None,
    };
    let num = format_number((out * 100.0).round() / 100.0);
    let title = format!("{num} {t}");
    Some(ConvertResult {
        title: title.clone(),
        subtitle: format!("{} {f} → {t}", format_number(val)),
        copy_value: num,
        icon: "󰔏",
    })
}

fn is_known_currency(code: &str) -> bool {
    matches!(
        code,
        "USD"
            | "EUR"
            | "UAH"
            | "GBP"
            | "PLN"
            | "CHF"
            | "CAD"
            | "AUD"
            | "JPY"
            | "CNY"
            | "CZK"
            | "SEK"
            | "NOK"
            | "DKK"
            | "TRY"
            | "INR"
            | "BRL"
            | "KRW"
            | "MDL"
            | "RON"
            | "HUF"
            | "ILS"
            | "AED"
    )
}

fn try_convert_currency(val: f64, from: &str, to: &str) -> Option<ConvertResult> {
    let f = from.trim().to_ascii_uppercase();
    let t = to.trim().to_ascii_uppercase();
    if f.len() != 3 || t.len() != 3 || !is_known_currency(&f) || !is_known_currency(&t) {
        return None;
    }
    let rates = load_rates()?;
    let rf = *rates.get(&f)?;
    let rt = *rates.get(&t)?;
    if rf <= 0.0 || rt <= 0.0 {
        return None;
    }
    let out = (val / rf) * rt;
    let rounded = (out * 100.0).round() / 100.0;
    let num = format!("{rounded:.2}");
    let clean_num = num.trim_end_matches('0').trim_end_matches('.').to_string();
    Some(ConvertResult {
        title: format!("{num} {t}"),
        subtitle: format!("{} {f} → {t} (cached FX)", format_number(val)),
        copy_value: clean_num,
        icon: "󰄬",
    })
}

pub fn eval_convert(input: &str) -> Option<ConvertResult> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return None;
    }
    // Split on " to ", " in ", or " -> " (case-insensitive)
    let low = trimmed.to_ascii_lowercase();
    let (lhs, rhs) = if let Some(idx) = low.find(" to ") {
        (&trimmed[..idx], &trimmed[idx + 4..])
    } else if let Some(idx) = low.find(" in ") {
        (&trimmed[..idx], &trimmed[idx + 4..])
    } else {
        let idx = low.find("->")?;
        (&trimmed[..idx], &trimmed[idx + 2..])
    };

    let lhs = lhs.trim();
    let rhs = rhs.trim();
    if lhs.is_empty() || rhs.is_empty() {
        return None;
    }

    // 1. Number base conversion
    if let Some(res) = try_convert_base(lhs, rhs) {
        return Some(res);
    }

    let (val, from_unit) = split_value_and_unit(lhs)?;

    // 2. Temperature
    if let Some(res) = try_convert_temp(val, &from_unit, rhs) {
        return Some(res);
    }

    // Special disambiguation: "m" as minutes when target is time, or "ms" as m/s when target is speed
    let (fu, tu) = {
        let f_low = from_unit.to_ascii_lowercase();
        let t_low = rhs.to_ascii_lowercase();
        let f_res = if f_low == "m" && matches!(t_low.as_str(), "ms" | "s" | "sec" | "min" | "h" | "hr" | "d" | "w") {
            Some((UnitFamily::Time, 60.0, "min"))
        } else if f_low == "ms" && matches!(t_low.as_str(), "kmh" | "km/h" | "kph" | "mph" | "kn" | "kt") {
            Some((UnitFamily::Speed, 1.0, "m/s"))
        } else {
            unit_factor(&from_unit)
        };
        let t_res = if t_low == "m" && matches!(f_low.as_str(), "ms" | "s" | "sec" | "min" | "h" | "hr" | "d" | "w") {
            Some((UnitFamily::Time, 60.0, "min"))
        } else if t_low == "ms" && matches!(f_low.as_str(), "kmh" | "km/h" | "kph" | "mph" | "kn" | "kt") {
            Some((UnitFamily::Speed, 1.0, "m/s"))
        } else {
            unit_factor(rhs)
        };
        (f_res, t_res)
    };

    // 3. Physical units
    if let (Some((ff, fmul, flbl)), Some((tf, tmul, tlbl))) = (fu, tu) {
        if ff == tf {
            let out = val * fmul / tmul;
            let rounded = (out * 10000.0).round() / 10000.0;
            let num = format_number(rounded);
            return Some(ConvertResult {
                title: format!("{num} {tlbl}"),
                subtitle: format!("{} {flbl} → {tlbl}", format_number(val)),
                copy_value: num,
                icon: "󰑭",
            });
        }
    }

    // 4. Currency conversion (cached 12h)
    try_convert_currency(val, &from_unit, rhs)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn converts_bases_hex_bin_dec_oct() {
        assert_eq!(eval_convert("0xff to bin").unwrap().copy_value, "0b11111111");
        assert_eq!(eval_convert("255 to hex").unwrap().copy_value, "0xff");
        assert_eq!(eval_convert("0b10110 to dec").unwrap().copy_value, "22");
        assert_eq!(eval_convert("42 in oct").unwrap().copy_value, "0o52");
    }

    #[test]
    fn converts_length_temp_and_data_units() {
        let km = eval_convert("10 km to mi").unwrap();
        assert!(km.copy_value.starts_with("6.213"));
        assert_eq!(eval_convert("100 c to f").unwrap().copy_value, "212");
        assert_eq!(eval_convert("32 f to c").unwrap().copy_value, "0");
        let gb = eval_convert("1024 MiB to GiB").unwrap();
        assert_eq!(gb.copy_value, "1");
        let dec_gb = eval_convert("1000 MiB to GB").unwrap();
        assert!(dec_gb.copy_value.starts_with("1.048"));
    }
}
